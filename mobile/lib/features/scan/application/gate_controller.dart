import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_exception.dart';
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
  }

  final String _eventVenueId;
  final ScanRepository _repo;
  final GateStore _store;
  String? _deviceId;

  Future<void> _init() async {
    _deviceId = await _store.readDeviceId();
    if (_deviceId == null) {
      _deviceId = 'app-${const Uuid().v4()}';
      await _store.writeDeviceId(_deviceId!);
    }
    final snap = await _store.load(_eventVenueId);
    if (snap == null) {
      if (mounted) state = state.copyWith(loading: false);
      return;
    }
    try {
      final gate = await _open(snap);
      if (mounted) {
        state = state.copyWith(loading: false, snapshot: snap, gate: gate);
      }
    } on GateListError catch (e) {
      if (mounted) state = state.copyWith(loading: false, error: e.reason);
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
    state = state.copyWith(loading: true, clearError: true);
    try {
      final key = await _repo.signingKey();
      final previous = state.snapshot;
      if (previous != null && previous.key.keyId != key.keyId) {
        // The ticket key never changes silently; a rotation is announced.
        state = state.copyWith(loading: false, error: 'key_changed');
        return;
      }
      final manifest = await _repo.offlineManifest(_eventVenueId);
      if (manifest.keyId != key.keyId) {
        state = state.copyWith(loading: false, error: 'signature');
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
      await _store.save(_eventVenueId, snap);
      state = state.copyWith(loading: false, snapshot: snap, gate: gate);
    } on GateListError catch (e) {
      state = state.copyWith(loading: false, error: e.reason);
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e);
    }
  }

  /// [input] is a scanned QR payload or a typed SMS code.
  Future<GateDecision?> check(String input, {required bool entry}) async {
    final gate = state.gate;
    final snap = state.snapshot;
    final text = input.trim();
    if (gate == null || snap == null || text.isEmpty) return null;
    final isQr = text.startsWith('NAFAR');
    final decision = isQr
        ? await gate.scan(qr: text, entry: entry)
        : await gate.scan(code: text, entry: entry);
    final scan = ScanRequest(
      scanId: const Uuid().v4(),
      qrPayload: isQr ? text : null,
      code: isQr ? null : text,
      direction: entry ? ScanDirection.entry : ScanDirection.exit,
      deviceId: _deviceId ?? 'app',
      scannedAt: DateTime.now(),
      localResult: decision.result.apiValue,
    );
    final next = snap.copyWith(
      inside: {...gate.inside},
      pending: [...snap.pending, scan],
    );
    await _store.save(_eventVenueId, next);
    state = state.copyWith(snapshot: next, lastDecision: decision);
    unawaited(sync());
    return decision;
  }

  /// Sends unsynced scans; safe to call any time (idempotent server-side).
  Future<void> sync() async {
    final snap = state.snapshot;
    if (snap == null || snap.pending.isEmpty || state.syncing) return;
    state = state.copyWith(syncing: true);
    final sent = snap.pending;
    try {
      final out = await _repo.batch(_eventVenueId, sent);
      final done = {for (final o in out) o.scanId};
      final flagged = out.where((o) => o.flagged && !o.replayed).length;
      final current = state.snapshot ?? snap;
      final next = current.copyWith(
        pending:
            current.pending.where((s) => !done.contains(s.scanId)).toList(),
        flagged: current.flagged + flagged,
        lastSync: DateTime.now(),
      );
      await _store.save(_eventVenueId, next);
      if (mounted) state = state.copyWith(snapshot: next, syncing: false);
    } on ApiException {
      // Offline: the scans stay queued on the device.
      if (mounted) state = state.copyWith(syncing: false);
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
