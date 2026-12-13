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

  /// Scan ids the server refuses to read (HTTP 422).
  Set<String> unreadable = <String>{};

  /// Status returned for every batch (e.g. 401 once the session expired).
  int? refuseWith;

  /// Public key served instead of NAFAR's (with NAFAR's key id).
  String? servedKey;

  void _net() {
    if (!online) {
      throw const ApiException(message: 'offline', isNetworkError: true);
    }
  }

  @override
  Future<SigningKey> signingKey() async {
    _net();
    return SigningKey(
        keyId: _fx['key_id'] as String,
        publicKey: servedKey ?? _fx['public_key'] as String);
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
    if (refuseWith != null) {
      throw ApiException(message: 'refused', statusCode: refuseWith);
    }
    if (scans.any((s) => unreadable.contains(s.scanId))) {
      throw const ApiException(message: 'unprocessable', statusCode: 422);
    }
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
    expect(repo.synced.first.code, (_fx['code'] as String).replaceAll('-', ''));
    ctrl.dispose();
  });

  test('two quick checks are applied one after the other', () async {
    final repo = FakeScanRepository()..online = false;
    final ctrl = GateController(_evId, repo, GateStore(InMemorySecureStore()));
    await _settle();
    repo.online = true;
    await ctrl.downloadList();
    repo.online = false;
    final qr = _fx['qr_valid'] as String;
    final both = await Future.wait([
      ctrl.check(qr, entry: true),
      ctrl.check(qr, entry: true),
    ]);
    expect(both.map((d) => d!.result),
        [GateResult.accepted, GateResult.alreadyInside]);
    await _settle();
    expect(ctrl.state.pending, 2);
    ctrl.dispose();
  });

  test('typing mistakes are not queued for the server', () async {
    final repo = FakeScanRepository();
    final ctrl = GateController(_evId, repo, GateStore(InMemorySecureStore()));
    await _settle();
    await ctrl.downloadList();
    repo.online = false;
    for (final junk in ['hello', 'ABCD', 'x' * 300]) {
      expect((await ctrl.check(junk, entry: true))!.result, GateResult.invalid);
    }
    await _settle();
    expect(ctrl.state.pending, 0);
    // A well-formed code is queued in its normalised form.
    final typed = (_fx['code'] as String).toLowerCase();
    expect((await ctrl.check(typed, entry: true))!.result, GateResult.accepted);
    await _settle();
    expect(ctrl.state.snapshot!.pending.single.code,
        (_fx['code'] as String).replaceAll('-', ''));
    ctrl.dispose();
  });

  test('a scan the server cannot read does not block the queue', () async {
    final repo = FakeScanRepository();
    final ctrl = GateController(_evId, repo, GateStore(InMemorySecureStore()));
    await _settle();
    await ctrl.downloadList();
    repo.online = false;
    await ctrl.check(_fx['qr_valid'] as String, entry: true);
    await ctrl.check(_fx['code'] as String, entry: true);
    await _settle();
    expect(ctrl.state.pending, 2);
    repo.unreadable = {ctrl.state.snapshot!.pending.first.scanId};
    repo.online = true;
    await ctrl.sync();
    expect(ctrl.state.pending, 0);
    expect(repo.synced.length, 1);
    expect(ctrl.state.syncing, isFalse);
    ctrl.dispose();
  });

  test('a signed-out session keeps every scan queued', () async {
    final repo = FakeScanRepository();
    final ctrl = GateController(_evId, repo, GateStore(InMemorySecureStore()));
    await _settle();
    await ctrl.downloadList();
    repo.refuseWith = 401;
    await ctrl.check(_fx['qr_valid'] as String, entry: true);
    await _settle();
    await ctrl.sync();
    expect(ctrl.state.pending, 1);
    repo.refuseWith = null;
    await ctrl.sync();
    expect(ctrl.state.pending, 0);
    ctrl.dispose();
  });

  test('a different key under NAFAR\'s key id is refused', () async {
    final repo = FakeScanRepository()
      ..servedKey = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
    final ctrl = GateController(_evId, repo, GateStore(InMemorySecureStore()));
    await _settle();
    await ctrl.downloadList();
    expect(ctrl.state.gate, isNull);
    ctrl.dispose();
    // A key the server signs with is accepted, then pinned: a later swap fails.
    final store = GateStore(InMemorySecureStore());
    final ok = GateController(_evId, FakeScanRepository(), store);
    await _settle();
    await ok.downloadList();
    expect(ok.state.gate, isNotNull);
    expect(await GateController.keyIdOf(_fx['public_key'] as String),
        _fx['key_id']);
    ok.dispose();
    final swapped = GateController(_evId, repo, store);
    await _settle();
    await swapped.downloadList();
    expect(swapped.state.error, 'key_changed');
    swapped.dispose();
  });

  test('a scan that could not be saved is undone', () async {
    final secure = _FlakyStore();
    final ctrl = GateController(_evId, FakeScanRepository(), GateStore(secure));
    await _settle();
    await ctrl.downloadList();
    secure.failWrites = true;
    final qr = _fx['qr_valid'] as String;
    await expectLater(ctrl.check(qr, entry: true), throwsA(isA<StateError>()));
    secure.failWrites = false;
    expect((await ctrl.check(qr, entry: true))!.result, GateResult.accepted);
    ctrl.dispose();
  });

  test('another staff account on the phone does not get these scans', () async {
    String token(String sub) => 'x.${base64Url.encode(utf8.encode(
          jsonEncode({'sub': sub}),
        )).replaceAll('=', '')}.y';
    final secure = InMemorySecureStore();
    final repo = FakeScanRepository()..online = true;
    await secure.writeToken(token('agent-a'));
    final a = GateController(_evId, repo, GateStore(secure));
    await _settle();
    await a.downloadList();
    repo.online = false;
    await a.check(_fx['qr_valid'] as String, entry: true);
    await _settle();
    a.dispose();
    await secure.writeToken(token('agent-b'));
    final b = GateController(_evId, repo, GateStore(secure));
    await _settle();
    expect(b.state.snapshot, isNull);
    b.dispose();
    await secure.writeToken(token('agent-a'));
    final back = GateController(_evId, repo, GateStore(secure));
    await _settle();
    expect(back.state.pending, 1);
    back.dispose();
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

class _FlakyStore extends InMemorySecureStore {
  bool failWrites = false;

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('disk full');
    return super.write(key, value);
  }
}
