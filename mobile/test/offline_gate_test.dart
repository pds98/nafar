import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/features/scan/domain/offline_gate.dart';

/// Vectors signed by the backend (test/fixtures/offline_gate_vectors.json):
/// the Dart gate must agree with the server byte for byte.
void main() {
  final fx = jsonDecode(
    File('test/fixtures/offline_gate_vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final manifest = fx['manifest'] as Map<String, dynamic>;

  Future<OfflineGate> open({String? payload}) => OfflineGate.open(
        publicKeyB64u: fx['public_key'] as String,
        payload: payload ?? manifest['payload'] as String,
        signatureB64u: manifest['signature'] as String,
      );

  test('a genuine ticket gets in once, then exits', () async {
    final gate = await open();
    expect(gate.ticketCount, 3);
    final d = await gate.scan(qr: fx['qr_valid'] as String);
    expect(d.result, GateResult.accepted);
    expect(d.ticketId, fx['qr_valid_ticket']);
    expect((await gate.scan(qr: fx['qr_valid'] as String)).result,
        GateResult.alreadyInside);
    expect((await gate.scan(qr: fx['qr_valid'] as String, entry: false)).result,
        GateResult.accepted);
  });

  test('forged, revoked and other-venue tickets are refused', () async {
    final gate = await open();
    expect((await gate.scan(qr: fx['qr_forged'] as String)).result,
        GateResult.invalid);
    expect((await gate.scan(qr: fx['qr_other_venue'] as String)).result,
        GateResult.invalid);
    expect((await gate.scan(qr: fx['qr_revoked'] as String)).result,
        GateResult.revoked);
    expect((await gate.scan(qr: 'NAFAR1.x.y')).result, GateResult.invalid);
  });

  test('the SMS code lets the whole party in, one person at a time', () async {
    final gate = await open();
    final typed = (fx['code'] as String).toLowerCase().replaceAll('-', ' ');
    final party = (fx['code_party'] as List).cast<String>();
    final first = await gate.scan(code: typed);
    final second = await gate.scan(code: typed);
    expect([first.ticketId, second.ticketId], party);
    expect((await gate.scan(code: typed)).result, GateResult.alreadyInside);
    expect((await gate.scan(code: 'ZZZZZ-ZZZZZ')).result, GateResult.invalid);
    // Leaving with the code lets out someone of the party who is inside.
    final out = await gate.scan(code: typed, entry: false);
    expect(out.result, GateResult.accepted);
    expect(party, contains(out.ticketId));
    expect((await gate.scan(code: typed)).result, GateResult.accepted);
  });

  test('a gate always lets people out, even if they came in elsewhere',
      () async {
    final gate = await open();
    expect((await gate.scan(qr: fx['qr_valid'] as String, entry: false)).result,
        GateResult.accepted);
    // Cancelled while inside (e.g. list refreshed): they may still leave.
    gate.inside.add(fx['qr_revoked_ticket'] as String? ??
        (await gate.ticketFromQr(fx['qr_revoked'] as String))!);
    expect(
        (await gate.scan(qr: fx['qr_revoked'] as String, entry: false)).result,
        GateResult.accepted);
  });

  test('a signed list in an unknown shape is refused, not half-opened',
      () async {
    expect(() => open(payload: 'not json'), throwsA(isA<GateListError>()));
  });

  test('a tampered staff list is refused', () async {
    final body = jsonDecode(manifest['payload'] as String) as Map;
    (body['valid_tickets'] as List).add('00000000-0000-4000-8000-000000000000');
    expect(
        () => open(payload: jsonEncode(body)), throwsA(isA<GateListError>()));
  });

  test('code normalisation matches the server', () {
    expect(normalizeCode('ycqzq-rwb68'), 'YCQZQRWB68');
    expect(normalizeCode(' ycqzq rwb68 '), 'YCQZQRWB68');
    expect(normalizeCode('o1il-234567'), '0111' '234567');
    expect(normalizeCode('ycqz-qrwb'), null); // old 8-character length
    expect(normalizeCode('U123456789'), null); // U is not in the alphabet
    expect(normalizeCode('ZZZZ\u00b2-ZZZZZ'), null); // non-ASCII digit
    expect(normalizeCode('\uff39CQZQRWB68'), null); // full-width letter
  });
}
