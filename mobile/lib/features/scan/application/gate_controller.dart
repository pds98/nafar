import 'dart:async';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/config/app_config.dart';
import '../../../core/models/scan.dart';
import '../data/gate_store.dart';
import '../data/scan_repository.dart';
import '../domain/offline_gate.dart';

class GateState {
  const GateState({
    this.loading = true,
    this.snapshot,
    this.gate,
    this.lastDecision,
    this.syncing = false,
    this.error,
  });

  final bool loading;
  final GateSnapshot? snapshot;
  final OfflineGate? gate;
  final GateDecision? lastDecision;
  final bool syncing;

  /// `signature` (list not signed by NAFAR), `key_changed`, `wrong_list`, or
  /// an [ApiException] from the last network call.
  final Object? error;

  int get pending => snapshot?.pending.length ?? 0;

  GateState copyWith({
    bool? loading,
    GateSnapshot? snapshot,
    OfflineGate? gate,
    GateDecision? lastDecision,
    bool? syncing,
    Object? error,
    bool clearError = false,
  }) =>
      GateState(
        loading: loading ?? this.loading,
        snapshot: snapshot ?? this.snapshot,
        gate: gate ?? this.gate,
        lastDecision: lastDecision ?? this.lastDecision,
        syncing: syncing ?? this.syncing,
        error: clearError ? null : (error ?? this.error),
      );
}

/// One entrance: decides locally (online or not), then syncs in the background.
class GateController extends StateNotifier<GateState> {
  GateController(this._eventVenueId, this._repo, this._store)
      : super(const GateState()) {
    unawaited(_init());
    // Retry regularly: pending scans leave as soon as the network is back.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => sync());
  }

  final String _eventVenueId;
  final ScanRepository _repo;
  final GateStore _store;
  String? _deviceId;
  Timer? _timer;

  /// Serialises gate decisions: a double tap must never lose a scan.
  Future<void> _chain = Future<void>.value();

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Updates the state unless the screen is gone (reads it only if mounted).
  void _patch(GateState Function(GateState) update) {
    if (mounted) state = update(state);
  }

  Future<void> _init() async {
    _deviceId = await _store.readDeviceId();
    if (_deviceId == null) {
      _deviceId = 'app-${const Uuid().v4()}';
      await _store.writeDeviceId(_deviceId!);
    }
    final snap = await _store.load(_eventVenueId);
    if (snap == null) {
      _patch((s) => s.copyWith(loading: false));
      return;
    }
    try {
      final gate = await _open(snap);
      _patch((s) => s.copyWith(loading: false, snapshot: snap, gate: gate));
    } on GateListError catch (e) {
      // Unusable stored list: keep the snapshot (pending scans still sync)
      // and let staff download a fresh list.
      _patch(
          (s) => s.copyWith(loading: false, snapshot: snap, error: e.reason));
    }
  }

  /// Key id as the server computes it, derived here from the key itself so a
  /// server (or network) can never vouch for a key it supplies.
  static Future<String> keyIdOf(String publicKeyB64u) async {
    final digest = await Sha256().hash(unb64u(publicKeyB64u));
    return digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .substring(0, 16);
  }

  Future<OfflineGate> _open(GateSnapshot snap) async {
    final gate = await OfflineGate.open(
      publicKeyB64u: snap.key.publicKey,
      payload: snap.manifest.payload,
      signatureB64u: snap.manifest.signature,
      inside: {...snap.inside},
    );
    if (gate.eventVenueId != _eventVenueId) {
      throw const GateListError('wrong_list');
    }
    return gate;
  }

  /// Downloads (or refreshes) the signed list. Needs the network once. Runs
  /// in turn with gate decisions, so a refresh never loses who is inside.
  Future<void> downloadList() {
    final done = Completer<void>();
    _chain = _chain.then((_) async {
      try {
        await _downloadList();
      } finally {
        done.complete();
      }
    });
    return done.future;
  }

  Future<void> _downloadList() async {
    _patch((s) => s.copyWith(loading: true, clearError: true));
    try {
      final key = await _repo.signingKey();
      // The ticket key never changes silently: it must match the key id built
      // into release apps (recomputed from the key itself), or else the exact
      // key this device pinned first. Release builds without one refuse.
      if (AppConfig.ticketKeyId.isEmpty && kReleaseMode) {
        _patch((s) => s.copyWith(loading: false, error: 'key_changed'));
        return;
      }
      final publicKey = key.publicKey;
      final String keyId;
      try {
        keyId = await keyIdOf(publicKey);
      } on Object {
        _patch((s) => s.copyWith(loading: false, error: 'signature'));
        return;
      }
      final pinned = await _store.readPinnedPublicKey();
      final trusted = AppConfig.ticketKeyId.isNotEmpty
          ? keyId == AppConfig.ticketKeyId
          : pinned == null || pinned == publicKey;
      if (!trusted) {
        _patch((s) => s.copyWith(loading: false, error: 'key_changed'));
        return;
      }
      final previous = state.snapshot;
      final manifest = await _repo.offlineManifest(_eventVenueId);
      if (manifest.keyId != keyId) {
        _patch((s) => s.copyWith(loading: false, error: 'signature'));
        return;
      }
      final snap = GateSnapshot(
        key: key,
        manifest: manifest,
        inside: previous?.inside ?? const <String>{},
        pending: previous?.pending ?? const <ScanRequest>[],
        flagged: previous?.flagged ?? 0,
        lastSync: previous?.lastSync,
      );
      final gate = await _open(snap);
      await _store.writePinnedPublicKey(publicKey);
      // Scans made while the list was downloading must not be lost.
      final latest = state.snapshot;
      final merged = latest == null
          ? snap
          : snap.copyWith(
              inside: {...latest.inside},
              pending: latest.pending,
              flagged: latest.flagged,
              lastSync: latest.lastSync,
            );
      gate.inside
        ..clear()
        ..addAll(merged.inside);
      await _store.save(_eventVenueId, merged);
      _patch((s) => s.copyWith(loading: false, snapshot: merged, gate: gate));
    } on GateListError catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e.reason));
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    } on Object catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    }
  }

  /// [input] is a scanned QR payload or a typed SMS code. Decisions run one
  /// after the other, so overlapping taps never drop a scan.
  Future<GateDecision?> check(String input, {required bool entry}) {
    final done = Completer<GateDecision?>();
    _chain = _chain.then((_) async {
      try {
        done.complete(await _check(input, entry: entry));
      } on Object catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  Future<GateDecision?> _check(String input, {required bool entry}) async {
    final gate = state.gate;
    final text = input.trim();
    if (gate == null || state.snapshot == null || text.isEmpty) return null;
    final isQr = text.startsWith('NAFAR');
    final code = isQr ? null : normalizeCode(text);
    if ((!isQr && code == null) || text.length > maxInputLength) {
      // Not a NAFAR ticket nor a well-formed code: nobody was let in, and
      // there is nothing worth sending to the server.
      final d = const GateDecision(GateResult.invalid);
      _patch((s) => s.copyWith(lastDecision: d));
      return d;
    }
    final before = {...gate.inside};
    final decision = isQr
        ? await gate.scan(qr: text, entry: entry)
        : await gate.scan(code: code, entry: entry);
    final scan = ScanRequest(
      scanId: const Uuid().v4(),
      qrPayload: isQr ? text : null,
      code: code,
      direction: entry ? ScanDirection.entry : ScanDirection.exit,
      deviceId: _deviceId ?? 'app',
      scannedAt: DateTime.now(),
      localResult: decision.result.apiValue,
    );
    final current = state.snapshot!; // re-read after the awaits above
    final next = current.copyWith(
      inside: {...gate.inside},
      pending: [...current.pending, scan],
    );
    try {
      await _store.save(_eventVenueId, next);
    } on Object {
      // Not saved means not recorded: undo, so the same person can be checked
      // again instead of being told they are already inside.
      gate.inside
        ..clear()
        ..addAll(before);
      rethrow;
    }
    _patch((s) => s.copyWith(snapshot: next, lastDecision: decision));
    unawaited(sync());
    return decision;
  }

  /// Longest input sent to the server (`ScanIn.qr_payload` max length).
  static const maxInputLength = 200;

  /// Sends unsynced scans; safe to call any time (idempotent server-side).
  static bool _unreadable(ApiException e) =>
      !e.isNetworkError && (e.statusCode == 400 || e.statusCode == 422);

  Future<void> sync() async {
    final snap = state.snapshot;
    if (!mounted || snap == null || snap.pending.isEmpty || state.syncing) {
      return;
    }
    _patch((s) => s.copyWith(syncing: true));
    try {
      final sent = snap.pending;
      var outcomes = <ScanOutcome>[];
      final dropped = <String>{};
      try {
        outcomes = await _repo.batch(_eventVenueId, sent);
      } on ApiException catch (e) {
        if (!_unreadable(e)) rethrow;
        // A malformed scan must not block the whole queue forever: send them
        // one by one and set aside only those the server cannot read. Any
        // other refusal (signed out, no access, offline) keeps them queued.
        for (final s in sent) {
          try {
            outcomes.addAll(await _repo.batch(_eventVenueId, [s]));
          } on ApiException catch (e2) {
            if (!_unreadable(e2)) rethrow;
            dropped.add(s.scanId);
          }
        }
      }
      final done = {for (final o in outcomes) o.scanId, ...dropped};
      final flagged = outcomes.where((o) => o.flagged && !o.replayed).length;
      // The screen may have closed meanwhile: the server has these scans, so
      // still record that on the device (from storage) to avoid resending.
      final current = mounted
          ? (state.snapshot ?? snap)
          : (await _store.load(_eventVenueId) ?? snap);
      final next = current.copyWith(
        pending:
            current.pending.where((s) => !done.contains(s.scanId)).toList(),
        flagged: current.flagged + flagged,
        lastSync: DateTime.now(),
      );
      await _store.save(_eventVenueId, next);
      _patch((s) => s.copyWith(snapshot: next, syncing: false));
    } on Object {
      // Offline (or any other failure): the scans stay queued on the device.
      _patch((s) => s.copyWith(syncing: false));
    }
  }
}

final gateControllerProvider =
    StateNotifierProvider.autoDispose.family<GateController, GateState, String>(
  (ref, eventVenueId) => GateController(
    eventVenueId,
    ref.watch(scanRepositoryProvider),
    ref.watch(gateStoreProvider),
  ),
);

/// Entrances for this staff member; the last list is kept for offline use.
final myGatesProvider = FutureProvider.autoDispose<List<Gate>>((ref) async {
  final store = ref.watch(gateStoreProvider);
  try {
    final gates = await ref.watch(scanRepositoryProvider).myGates();
    await store.saveGates(gates);
    return gates;
  } on ApiException catch (e) {
    if (e.isNetworkError) {
      final cached = await store.loadGates();
      if (cached != null) return cached;
    }
    rethrow;
  }
});
