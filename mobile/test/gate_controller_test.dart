import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/models/scan.dart';
import 'package:nafar/features/scan/application/gate_controller.dart';
import 'package:nafar/features/scan/data/gate_store.dart';
import 'package:nafar/features/scan/data/scan_repository.dart';
import 'package:nafar/features/scan/domain/offline_gate.dart';
import 'package:nafar/features/scan/presentation/gate_screen.dart';

import 'helpers.dart';

final _fx = jsonDecode(
  File('test/fixtures/offline_gate_vectors.json').readAsStringSync(),
) as Map<String, dynamic>;
final _evId = (jsonDecode((_fx['manifest'] as Map)['payload'] as String)
    as Map)['event_venue_id'] as String;

/// Server double: serves the backend-signed fixture; can be switched offline.
class FakeScanRepository extends ScanRepository {
  FakeScanRepository() : super(Dio());

  bool online = true;
  final synced = <ScanRequest>[];
  Set<String> flagIds = <String>{};

  void _net() {
    if (!online) {
      throw const ApiException(message: 'offline', isNetworkError: true);
    }
  }

  @override
  Future<SigningKey> signingKey() async {
    _net();
    return SigningKey(
        keyId: _fx['key_id'] as String, publicKey: _fx['public_key'] as String);
  }

  @override
  Future<SignedManifest> offlineManifest(String eventVenueId) async {
    _net();
    final m = _fx['manifest'] as Map<String, dynamic>;
    return SignedManifest(
      keyId: m['key_id'] as String,
      payload: m['payload'] as String,
      signature: m['signature'] as String,
    );
  }

  @override
  Future<List<ScanOutcome>> batch(
      String eventVenueId, List<ScanRequest> scans) async {
    _net();
    synced.addAll(scans);
    return [
      for (final s in scans)
        ScanOutcome(
          scanId: s.scanId,
          result: ScanResult.accepted,
          flagged: flagIds.contains(s.scanId),
        ),
    ];
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  test('works offline, keeps scans across restarts, syncs when back', () async {
    final repo = FakeScanRepository();
    final store = GateStore(InMemorySecureStore());
    var ctrl = GateController(_evId, repo, store);
    await _settle();
    expect(ctrl.state.gate, isNull);

    await ctrl.downloadList();
    expect(ctrl.state.gate!.ticketCount, 3);

    repo.online = false;
    final d1 = await ctrl.check(_fx['code'] as String, entry: true);
    final d2 = await ctrl.check(_fx['qr_valid'] as String, entry: true);
    final d3 = await ctrl.check(_fx['qr_forged'] as String, entry: true);
    expect([d1!.result, d2!.result, d3!.result],
        [GateResult.accepted, GateResult.accepted, GateResult.invalid]);
    await _settle();
    expect(ctrl.state.pending, 3);

    // The phone restarts at the gate, still without network.
    ctrl.dispose();
    ctrl = GateController(_evId, repo, store);
    await _settle();
    expect(ctrl.state.pending, 3);
    expect((await ctrl.check(_fx['qr_valid'] as String, entry: true))!.result,
        GateResult.alreadyInside);
    await _settle(); // let the background sync attempt fail (offline)

    repo.online = true;
    repo.flagIds = {ctrl.state.snapshot!.pending.first.scanId};
    await ctrl.sync();
    expect(ctrl.state.pending, 0);
    expect(ctrl.state.snapshot!.flagged, 1);
    expect(repo.synced.map((s) => s.localResult), [
      'accepted',
      'accepted',
      'rejected_invalid',
      'rejected_already_inside'
    ]);
    expect(repo.synced.first.code, _fx['code']);
    ctrl.dispose();
  });

  testWidgets('gate screen shows the decision in plain words', (tester) async {
    final repo = FakeScanRepository();
    await tester.pumpWidget(testApp(
      GateScreen(eventVenueId: _evId),
      overrides: [scanRepositoryProvider.overrideWithValue(repo)],
    ));
    await tester.runAsync(_settle);
    await tester.pump();
    await tester.tap(find.text('Télécharger la liste'));
    await tester.runAsync(_settle);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), _fx['qr_valid'] as String);
    await tester.tap(find.text('Vérifier'));
    await tester.runAsync(_settle);
    await tester.pumpAndSettle();
    expect(find.text('Accès autorisé. Bienvenue !'), findsOneWidget);
    expect(find.text('Tout est synchronisé'), findsOneWidget);
  });
}
