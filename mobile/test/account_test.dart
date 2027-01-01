import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/core/l10n/locale_controller.dart';
import 'package:nafar/core/models/academy.dart';
import 'package:nafar/core/offline/offline_files.dart';
import 'package:nafar/core/widgets/error_view.dart';
import 'package:nafar/features/settings/presentation/account_screen.dart';
import 'package:nafar/features/settings/presentation/block.dart';
import 'package:nafar/features/settings/presentation/privacy_screen.dart';
import 'package:nafar/features/watch/presentation/search_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

typedef _Call = ({String method, String path, Object? data});

/// A small server: my account, a list of blocks, and what it was asked.
Dio _server(List<_Call> calls, {bool hasPassword = true}) => Dio()
  ..interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
    calls.add((method: r.method, path: r.path, data: r.data));
    Response<Object?> ok(Object? d, [int status = 200]) =>
        Response<Object?>(requestOptions: r, statusCode: status, data: d);
    final body = r.data is Map ? r.data as Map<dynamic, dynamic> : const <dynamic, dynamic>{};
    final wrong = (body['password'] ?? body['current_password'] ?? 'good') != 'good';
    if (wrong && hasPassword) {
      final res = ok(<String, dynamic>{
        'detail': <String, dynamic>{'code': 'wrong_password', 'message': 'Wrong password'},
      }, 403);
      return h.reject(DioException(requestOptions: r, response: res, type: DioExceptionType.badResponse));
    }
    h.resolve(switch ((r.method, r.path)) {
      ('GET', '/me') => ok(<String, dynamic>{
          'id': 'u1',
          'full_name': 'Awa Ndiaye',
          'phone': '+221770000000',
          'has_password': hasPassword,
          'roles': <dynamic>[],
        }),
      ('GET', '/me/blocks') => ok(<dynamic>[
          <String, dynamic>{'user_id': 'u9', 'display_name': 'Modou'},
        ]),
      ('POST', '/me/delete/code') => ok(<String, dynamic>{
          'expires_at': '2030-01-01T00:00:00Z',
          'simulated': true,
          'simulated_code': '123456',
        }, 202),
      ('POST', '/me/password') => ok(<String, dynamic>{'access_token': 'new-token'}),
      _ => ok(null, 204),
    });
  }));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('change my name, then my password', (tester) async {
    final calls = <_Call>[];
    final store = InMemorySecureStore();
    await tester.pumpWidget(testApp(const AccountScreen(),
        store: store, overrides: <Override>[dioProvider.overrideWithValue(_server(calls))]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-name')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('account-name-field')), ' Awa Diop ');
    await tester.tap(find.byKey(const Key('account-name-save')));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'PATCH').single.data, <String, dynamic>{'full_name': 'Awa Diop'});

    await tester.tap(find.byKey(const Key('account-password')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password-current')), 'bad');
    await tester.enterText(find.byKey(const Key('password-new')), 'longenough');
    await tester.tap(find.byKey(const Key('password-save')));
    await tester.pumpAndSettle();
    expect(find.text('Ce mot de passe n’est pas le bon.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('password-current')), 'good');
    await tester.tap(find.byKey(const Key('password-save')));
    await tester.pumpAndSettle();
    expect(await store.readToken(), 'new-token'); // this phone stays signed in
  });

  testWidgets('deleting asks for the password, then signs out', (tester) async {
    final calls = <_Call>[];
    final store = InMemorySecureStore();
    await store.writeToken('t');
    final files = MemoryOfflineFiles();
    await files.saveText('manifest:downloads', '{}');
    await files.saveUrl('verse', 'https://x.test/1.mp3');
    await tester.pumpWidget(testApp(const AccountScreen(), store: store, overrides: <Override>[
      dioProvider.overrideWithValue(_server(calls)),
      offlineFilesProvider.overrideWithValue(files),
    ]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delete-confirm'))); // nothing typed yet
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.path == '/me/delete'), isEmpty);
    await tester.enterText(find.byKey(const Key('delete-password')), 'bad');
    await tester.pump();
    await tester.tap(find.byKey(const Key('delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-error')), findsOneWidget);
    expect(await store.readToken(), 't');
    await tester.enterText(find.byKey(const Key('delete-password')), 'good');
    await tester.pump();
    await tester.tap(find.byKey(const Key('delete-confirm')));
    await tester.pumpAndSettle();
    expect(files.bytes, 0);
    await tester.tap(find.byKey(const Key('account-gone')));
    await tester.pumpAndSettle();
    expect(await store.readToken(), isNull);
  });

  testWidgets('an SMS account has no password to change, and is deleted with a code', (tester) async {
    final calls = <_Call>[];
    await tester.pumpWidget(testApp(const AccountScreen(),
        overrides: <Override>[dioProvider.overrideWithValue(_server(calls, hasPassword: false))]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-password')), findsNothing);
    await tester.tap(find.byKey(const Key('account-delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delete-password')), findsNothing);
    await tester.tap(find.byKey(const Key('delete-confirm'))); // no code yet
    await tester.tap(find.byKey(const Key('delete-send-code')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('delete-code')), '123456');
    await tester.pump();
    await tester.tap(find.byKey(const Key('delete-confirm')));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.path == '/me/delete').single.data, <String, dynamic>{'code': '123456'});
    expect(find.byKey(const Key('account-gone')), findsOneWidget);
  });

  testWidgets('block after a confirmation, and unblock from the list', (tester) async {
    final calls = <_Call>[];
    final over = <Override>[dioProvider.overrideWithValue(_server(calls))];
    bool? done;
    await tester.pumpWidget(testApp(
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () async => done = await confirmBlock(context, ref, 'u2', 'Modou'),
              child: const Text('go'),
            ),
          ),
        ),
        overrides: over));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const Key('block-confirm')));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect((calls.single.method, calls.single.path), ('PUT', '/me/blocks/u2'));

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(testApp(const BlockedScreen(), overrides: over));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unblock-u9')));
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'DELETE' && c.path == '/me/blocks/u9'), isTrue);
  });

  for (final lang in <String>['fr', 'en', 'ar', 'wo']) {
    testWidgets('privacy page and errors in $lang, never the server\'s own words', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(testApp(const PrivacyScreen(),
          locale: Locale(lang), overrides: <Override>[dioProvider.overrideWithValue(_server(<_Call>[]))]));
      await tester.pumpAndSettle();
      context = tester.element(find.byType(ListView));
      expect(find.text(context.l10n.privacyKeep), findsOneWidget);
      for (final (status, code) in <(int, String)>[
        (404, 'clip_not_found'),
        (409, 'some_new_code'),
        (500, 'oops'),
      ]) {
        final said = errorMessage(context, ApiException(message: 'raw words', statusCode: status, code: code));
        expect(said, isNot(contains('raw words')));
        expect(said, isNotEmpty);
      }
    });
  }

  test('the first launch follows the phone, French otherwise', () {
    expect(phoneLocale(const <Locale>[Locale('de'), Locale('ar', 'SA')]), const Locale('ar'));
    expect(phoneLocale(const <Locale>[Locale('pt')]), const Locale('fr'));
  });

  test('a surah is found by name or number, whatever the spelling', () {
    const all = <Surah>[
      Surah(number: 36, nameAr: 'يسٓ', nameTranslit: 'Ya-Sin', ayahs: 83),
      Surah(number: 67, nameAr: 'الملك', nameTranslit: 'Al-Mulk', ayahs: 30),
    ];
    expect(matchSurahs(all, 'yasin').single.number, 36);
    expect(matchSurahs(all, 'Al-Mulk').single.number, 67);
    expect(matchSurahs(all, 'الملك').single.number, 67);
    expect(matchSurahs(all, '36').single.number, 36);
    expect(matchSurahs(all, 'al'), isEmpty);
  });
}
