import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/token_storage.dart';
import '../../../core/models/json.dart';
import '../../../core/models/scan.dart';

/// What a gate keeps on the device so it survives restarts without network:
/// the signed list, the public key, who is inside, and unsynced scans.
///
/// Kept on logout on purpose: unsynced entries must never be lost.
class GateSnapshot {
  const GateSnapshot({
    required this.key,
    required this.manifest,
    this.inside = const <String>{},
    this.pending = const <ScanRequest>[],
    this.flagged = 0,
    this.lastSync,
  });

  factory GateSnapshot.fromJson(Json j) => GateSnapshot(
        key: SigningKey.fromJson(asJson(j['key'])),
        manifest: SignedManifest.fromJson(asJson(j['manifest'])),
        inside: {
          for (final t in (j['inside'] as List? ?? const [])) t as String
        },
        pending: jList(j, 'pending').map(ScanRequest.fromJson).toList(),
        flagged: (j['flagged'] as num?)?.toInt() ?? 0,
        lastSync: jDate(j, 'last_sync'),
      );

  final SigningKey key;
  final SignedManifest manifest;
  final Set<String> inside;
  final List<ScanRequest> pending;

  /// Scans the server flagged for a supervisor since the list was loaded.
  final int flagged;
  final DateTime? lastSync;

  GateSnapshot copyWith({
    Set<String>? inside,
    List<ScanRequest>? pending,
    int? flagged,
    DateTime? lastSync,
  }) =>
      GateSnapshot(
        key: key,
        manifest: manifest,
        inside: inside ?? this.inside,
        pending: pending ?? this.pending,
        flagged: flagged ?? this.flagged,
        lastSync: lastSync ?? this.lastSync,
      );

  Json toJson() => <String, dynamic>{
        'key': key.toJson(),
        'manifest': manifest.toJson(),
        'inside': inside.toList(),
        'pending': pending.map((s) => s.toJson()).toList(),
        'flagged': flagged,
        if (lastSync != null) 'last_sync': lastSync!.toUtc().toIso8601String(),
      };
}

class GateStore {
  GateStore(this._store);

  final SecureStore _store;

  static String _key(String eventVenueId) => 'nafar.gate.v2.$eventVenueId';
  static const gatesKey = 'nafar.gates.v1';
  static const deviceKey = 'nafar.gate.device_id';

  /// Ticket key id pinned by this device (one key for all entrances).
  static const pinnedKey = 'nafar.gate.key_id';

  Future<String?> readPinnedKeyId() => _store.read(pinnedKey);

  Future<void> writePinnedKeyId(String keyId) => _store.write(pinnedKey, keyId);

  Future<GateSnapshot?> load(String eventVenueId) async {
    final raw = await _store.read(_key(eventVenueId));
    if (raw == null) return null;
    try {
      return GateSnapshot.fromJson(asJson(jsonDecode(raw)));
    } on Object {
      return null;
    }
  }

  Future<void> save(String eventVenueId, GateSnapshot s) =>
      _store.write(_key(eventVenueId), jsonEncode(s.toJson()));

  Future<List<Gate>?> loadGates() async {
    final raw = await _store.read(gatesKey);
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as List)
          .map((g) => Gate.fromJson(asJson(g)))
          .toList();
    } on Object {
      return null;
    }
  }

  Future<void> saveGates(List<Gate> gates) =>
      _store.write(gatesKey, jsonEncode(gates.map((g) => g.toJson()).toList()));

  Future<String?> readDeviceId() => _store.read(deviceKey);

  Future<void> writeDeviceId(String id) => _store.write(deviceKey, id);
}

final gateStoreProvider = Provider<GateStore>(
  (ref) => GateStore(ref.watch(secureStoreProvider)),
);
