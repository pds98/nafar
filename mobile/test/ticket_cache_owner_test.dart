import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/auth/token_storage.dart';

import 'helpers.dart';

String fakeJwt(String sub) {
  String part(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'sub': sub})}.sig';
}

void main() {
  test('subjectOf reads the JWT subject', () {
    expect(SecureStore.subjectOf(fakeJwt('user-a')), 'user-a');
    expect(SecureStore.subjectOf('not-a-jwt'), isNull);
  });

  test('another account signing in erases the cached offline tickets',
      () async {
    final store = InMemorySecureStore();
    await store.storeSession(fakeJwt('user-a'));
    await store.write(SecureStore.ticketsOwnerKey, 'user-a');
    await store.write(SecureStore.ticketsCacheKey, '{"tickets":[]}');

    await store.storeSession(fakeJwt('user-a')); // same account: kept
    expect(await store.read(SecureStore.ticketsCacheKey), isNotNull);

    await store.storeSession(fakeJwt('user-b')); // different account: erased
    expect(await store.read(SecureStore.ticketsCacheKey), isNull);
    expect(await store.read(SecureStore.ticketsOwnerKey), isNull);
  });
}
