import 'dart:async';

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

  void _set(GateState next) {
    if (mounted) state = next;
  }

  Future<void> _init() async {
    _deviceId = await _store.readDeviceId();
    if (_deviceId == null) {
      _deviceId = 'app-${const Uuid().v4()}';
      await _store.writeDeviceId(_deviceId!);
    }
    final snap = await _store.load(_eventVenueId);
    if (snap == null) {
      _set(state.copyWith(loading: false));
      return;
    }
    try {
      final gate = await _open(snap);
      _set(state.copyWith(loading: false, snapshot: snap, gate: gate));
    } on GateListError catch (e) {
      _set(state.copyWith(loading: false, error: e.reason));
    }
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

  /// Downloads (or refreshes) the signed list. Needs the network once.
  Future<void> downloadList() async {
    _set(state.copyWith(loading: true, clearError: true));
    try {
      final key = await _repo.signingKey();
      // The ticket key never changes silently: it must match the key built
      // into release apps, or else the first key this device ever pinned.
      final expected = AppConfig.ticketKeyId.isNotEmpty
          ? AppConfig.ticketKeyId
          : await _store.readPinnedKeyId();
      if (expected != null && expected != key.keyId) {
        _set(state.copyWith(loading: false, error: 'key_changed'));
        return;
      }
      final previous = state.snapshot;
      final manifest = await _repo.offlineManifest(_eventVenueId);
      if (manifest.keyId != key.keyId) {
        _set(state.copyWith(loading: false, error: 'signature'));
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
      await _store.writePinnedKeyId(key.keyId);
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
      _set(state.copyWith(loading: false, snapshot: merged, gate: gate));
    } on GateListError catch (e) {
      _set(state.copyWith(loading: false, error: e.reason));
    } on ApiException catch (e) {
      _set(state.copyWith(loading: false, error: e));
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
      _set(state.copyWith(lastDecision: d));
      return d;
    }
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
    await _store.save(_eventVenueId, next);
    _set(state.copyWith(snapshot: next, lastDecision: decision));
    unawaited(sync());
    return decision;
  }

  /// Longest input sent to the server (`ScanIn.qr_payload` max length).
  static const maxInputLength = 200;

  /// Sends unsynced scans; safe to call any time (idempotent server-side).
  Future<void> sync() async {
    final snap = state.snapshot;
    if (!mounted || snap == null || snap.pending.isEmpty || state.syncing) {
      return;
    }
    _set(state.copyWith(syncing: true));
    try {
      final sent = snap.pending;
      var outcomes = <ScanOutcome>[];
      final dropped = <String>{};
      try {
        outcomes = await _repo.batch(_eventVenueId, sent);
      } on ApiException catch (e) {
        if (e.isNetworkError || (e.statusCode ?? 500) >= 500) rethrow;
        // A malformed scan must not block the whole queue forever: send them
        // one by one and set aside those the server cannot read.
        for (final s in sent) {
          try {
            outcomes.addAll(await _repo.batch(_eventVenueId, [s]));
          } on ApiException catch (e2) {
            if (e2.isNetworkError || (e2.statusCode ?? 500) >= 500) rethrow;
            dropped.add(s.scanId);
          }
        }
      }
      final done = {for (final o in outcomes) o.scanId, ...dropped};
      final flagged = outcomes.where((o) => o.flagged && !o.replayed).length;
      final current = state.snapshot ?? snap;
      final next = current.copyWith(
        pending:
            current.pending.where((s) => !done.contains(s.scanId)).toList(),
        flagged: current.flagged + flagged,
        lastSync: DateTime.now(),
      );
      await _store.save(_eventVenueId, next);
      _set(state.copyWith(snapshot: next, syncing: false));
    } on Object {
      // Offline (or any other failure): the scans stay queued on the device.
      _set(state.copyWith(syncing: false));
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
