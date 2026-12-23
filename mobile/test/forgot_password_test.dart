import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/auth/token_storage.dart';
import 'package:nafar/core/router/routes.dart';
import 'package:nafar/features/auth/application/auth_controller.dart';
import 'package:nafar/features/auth/data/auth_repository.dart';
import 'package:nafar/features/auth/presentation/forgot_password_screen.dart';

import 'helpers.dart';

class _FakeRepo extends Fake implements AuthRepository {
  _FakeRepo({this.available = true});

  final bool available;
  final List<String> asked = <String>[];
  final List<String> resets = <String>[];

  @override
  Future<PublicConfig> publicConfig() async =>
      const PublicConfig(captchaRequired: false);

  @override
  Future<PasswordResetRequest> forgotPassword(
    String identifier, {
    String? captchaToken,
  }) async {
    asked.add(identifier);
    return PasswordResetRequest(
      byEmail: identifier.contains('@'),
      deliveryAvailable: available,
    );
  }

  @override
  Future<String> resetPassword({
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    if (code != '123456') {
      throw const ApiException(
        message: 'Invalid or expired code',
        code: 'otp_invalid',
        statusCode: 422,
      );
    }
    resets.add('$identifier $newPassword');
    return 'tok';
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _FakeRepo repo, {
  String identifier = '',
}) async {
  await tester.pumpWidget(
    testApp(
      ForgotPasswordScreen(identifier: identifier),
      overrides: <Override>[
        authRepositoryProvider.overrideWithValue(repo),
        secureStoreProvider.overrideWithValue(InMemorySecureStore()),
      ],
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(ForgotPasswordScreen)),
  );
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void main() {
  test('reachable without a session', () {
    expect(Routes.public, contains(Routes.forgotPassword));
  });

  testWidgets('code by e-mail, wrong code, then new password signs in',
      (tester) async {
    final repo = _FakeRepo();
    final container = await _pump(tester, repo, identifier: 'awa@example.sn');
    await _tap(tester, 'reset-send');
    expect(repo.asked, <String>['awa@example.sn']);
    expect(find.textContaining('par e-mail'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('reset-code')), '999999');
    await tester.enterText(find.byKey(const Key('reset-password')), 'court');
    await _tap(tester, 'reset-submit');
    expect(repo.resets, isEmpty); // password too short

    await tester.enterText(
        find.byKey(const Key('reset-password')), 'nouveau-mot');
    await _tap(tester, 'reset-submit');
    expect(find.textContaining('Code incorrect'), findsOneWidget);
    expect(container.read(authControllerProvider).valueOrNull, isNot(true));

    await tester.enterText(find.byKey(const Key('reset-code')), '123456');
    await _tap(tester, 'reset-submit');
    expect(repo.resets, <String>['awa@example.sn nouveau-mot']);
    expect(container.read(authControllerProvider).valueOrNull, isTrue);
  });

  testWidgets('says to ask the team when nothing can be sent', (tester) async {
    await _pump(tester, _FakeRepo(available: false), identifier: '+221770000000');
    await _tap(tester, 'reset-send');
    expect(find.textContaining("l'équipe NAFAR"), findsOneWidget);
    expect(find.textContaining('vient de partir'), findsNothing);
    expect(find.byKey(const Key('reset-resend')), findsNothing);
  });

  testWidgets('a code given by the team needs no sending', (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);
    await _tap(tester, 'reset-have-code');
    expect(find.byKey(const Key('reset-code')), findsNothing); // who is it?
    await tester.enterText(
        find.byKey(const Key('reset-identifier')), '+221770000000');
    await _tap(tester, 'reset-have-code');
    expect(find.byKey(const Key('reset-code')), findsOneWidget);
    expect(repo.asked, isEmpty);
  });
}
