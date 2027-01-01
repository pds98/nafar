import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/app.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/auth/token_storage.dart';
import 'package:nafar/features/auth/application/auth_controller.dart';
import 'package:nafar/core/widgets/simulated_badge.dart';
import 'package:nafar/features/auth/data/auth_repository.dart';
import 'package:nafar/features/auth/presentation/captcha_sheet.dart';
import 'package:nafar/features/auth/presentation/phone_sign_in_screen.dart';

import 'helpers.dart';

/// Scripted [AuthRepository]: records calls, no HTTP.
class FakeAuthRepository extends Fake implements AuthRepository {
  FakeAuthRepository({
    this.simulatedCode = '424242',
    this.hasAccount = true,
    this.requestError,
    this.captchaRequired = false,
  });

  final bool captchaRequired;
  final List<String?> captchaTokens = <String?>[];

  final String? simulatedCode;
  final bool hasAccount;
  final ApiException? requestError;

  final List<String> requestedPhones = <String>[];
  final List<OtpVerifyRequest> verifyCalls = <OtpVerifyRequest>[];

  @override
  Future<PublicConfig> publicConfig() async =>
      PublicConfig(captchaRequired: captchaRequired);

  @override
  Future<OtpChallenge> requestOtp(
    String phone, {
    String? language,
    String? captchaToken,
  }) async {
    requestedPhones.add(phone);
    captchaTokens.add(captchaToken);
    if (requestError != null) throw requestError!;
    return OtpChallenge(
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      simulated: true,
      simulatedCode: simulatedCode,
    );
  }

  @override
  Future<OtpSession> verifyOtp(OtpVerifyRequest request) async {
    verifyCalls.add(request);
    if (!hasAccount &&
        (request.fullName == null || request.fullName!.isEmpty)) {
      throw const ApiException(
        message: 'full_name is required to create an account',
        code: ApiException.fullNameRequiredCode,
        statusCode: 422,
      );
    }
    return OtpSession(
      accessToken: 'tok-${request.code}',
      isNewUser: !hasAccount,
    );
  }
}

Future<void> _pumpScreen(
  WidgetTester tester,
  FakeAuthRepository repo, {
  InMemorySecureStore? store,
  CaptchaSolver? captcha,
}) async {
  await tester.pumpWidget(
    testApp(
      const PhoneSignInScreen(),
      store: store,
      overrides: [
        authRepositoryProvider.overrideWithValue(repo),
        if (captcha != null) captchaSolverProvider.overrideWithValue(captcha),
      ],
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _requestCodeFor(WidgetTester tester, String number) async {
  await tester.enterText(find.byKey(const Key('phone-number')), number);
  await _tapVisible(tester, find.byKey(const Key('phone-submit')));
}

void main() {
  // The first launch follows the phone's language: these texts are in French.
  setUp(() {
    final phone = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
    phone.localesTestValue = const <Locale>[Locale('fr')];
    addTearDown(phone.clearLocalesTestValue);
  });

  testWidgets('country picker: Canada +1 number is sent as E.164', (
    tester,
  ) async {
    final repo = FakeAuthRepository();
    await _pumpScreen(tester, repo);

    await _tapVisible(tester, find.byKey(const Key('phone-country-picker')));
    expect(find.text('Choisir le pays'), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('country-CA')));
    expect(find.text('+1'), findsOneWidget);

    await _requestCodeFor(tester, '(514) 555-0123');
    expect(repo.requestedPhones, <String>['+15145550123']);
  });

  testWidgets('phone step: +221 by default, E.164 sent, simulated code shown', (
    tester,
  ) async {
    final repo = FakeAuthRepository();
    await _pumpScreen(tester, repo);

    expect(find.text('+221'), findsOneWidget);
    expect(find.text('Autres options'), findsOneWidget);

    await _requestCodeFor(tester, '77 123 45 67');

    expect(repo.requestedPhones, <String>['+221771234567']);
    expect(find.byKey(const Key('otp-code')), findsOneWidget);
    expect(find.byType(SimulatedBadge), findsOneWidget);
    expect(find.text('Simulé'), findsOneWidget);
    expect(find.text('Code de test : 424242'), findsOneWidget);
    expect(find.textContaining('+221 77 123 45 67'), findsOneWidget);
  });

  testWidgets('bot check runs before each SMS when the server asks for it', (
    tester,
  ) async {
    final repo = FakeAuthRepository(captchaRequired: true);
    final asked = <String>[];
    await _pumpScreen(tester, repo, captcha: (context, language) async {
      asked.add(language);
      return 'tok-1';
    });

    await _requestCodeFor(tester, '77 123 45 67');
    expect(asked, <String>['fr']);
    expect(repo.captchaTokens, <String?>['tok-1']);
    expect(find.byKey(const Key('otp-code')), findsOneWidget);
  });

  testWidgets('closing the bot check sends nothing', (tester) async {
    final repo = FakeAuthRepository(captchaRequired: true);
    await _pumpScreen(tester, repo, captcha: (context, language) async => null);

    await _requestCodeFor(tester, '77 123 45 67');
    expect(repo.requestedPhones, isEmpty);
    expect(find.byKey(const Key('otp-code')), findsNothing);
  });

  testWidgets('no bot check when the server does not ask for it',
      (tester) async {
    final repo = FakeAuthRepository();
    var asked = 0;
    await _pumpScreen(tester, repo, captcha: (context, language) async {
      asked++;
      return 'x';
    });
    await _requestCodeFor(tester, '77 123 45 67');
    expect(asked, 0);
    expect(repo.captchaTokens, <String?>[null]);
  });

  testWidgets('invalid phone is rejected before any request', (tester) async {
    final repo = FakeAuthRepository();
    await _pumpScreen(tester, repo);

    await _requestCodeFor(tester, '7712');

    expect(repo.requestedPhones, isEmpty);
    expect(
      find.text("Numéro invalide. Vérifiez l'indicatif et le numéro."),
      findsOneWidget,
    );
  });

  testWidgets('resend is locked for 60 s', (tester) async {
    final repo = FakeAuthRepository();
    await _pumpScreen(tester, repo);
    await _requestCodeFor(tester, '771234567');

    expect(find.text('Renvoyer le code dans 60 s'), findsOneWidget);
    final resend = find.byKey(const Key('otp-resend'));
    expect(tester.widget<TextButton>(resend).onPressed, isNull);

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Renvoyer le code dans 30 s'), findsOneWidget);

    await tester.pump(const Duration(seconds: 31));
    expect(find.text('Renvoyer le code'), findsOneWidget);
    expect(tester.widget<TextButton>(resend).onPressed, isNotNull);

    await _tapVisible(tester, resend);
    expect(repo.requestedPhones, <String>['+221771234567', '+221771234567']);
    expect(find.text('Un nouveau code a été envoyé.'), findsOneWidget);
  });

  testWidgets('existing account signs in with the 6-digit code', (
    tester,
  ) async {
    final repo = FakeAuthRepository();
    final store = InMemorySecureStore();
    await _pumpScreen(tester, repo, store: store);
    await _requestCodeFor(tester, '771234567');

    // Typing the sixth digit submits.
    await tester.enterText(find.byKey(const Key('otp-code')), '424242');
    await tester.pumpAndSettle();

    expect(repo.verifyCalls, hasLength(1));
    expect(repo.verifyCalls.single.phone, '+221771234567');
    expect(repo.verifyCalls.single.fullName, isNull);
    expect(await store.readToken(), 'tok-424242');
  });

  testWidgets(
    'full_name_required: asks for a name and resubmits the SAME code',
    (tester) async {
      final repo = FakeAuthRepository(hasAccount: false);
      final store = InMemorySecureStore();
      await _pumpScreen(tester, repo, store: store);
      await _requestCodeFor(tester, '771234567');

      await tester.enterText(find.byKey(const Key('otp-code')), '135790');
      await tester.pumpAndSettle();

      // First attempt: no name -> full_name_required, no token stored.
      expect(repo.verifyCalls, hasLength(1));
      expect(await store.readToken(), isNull);
      expect(find.text('Bienvenue sur NAFAR'), findsOneWidget);
      final nameField = find.byKey(const Key('otp-full-name'));
      expect(nameField, findsOneWidget);

      // Empty name is refused locally.
      await _tapVisible(tester, find.byKey(const Key('otp-submit')));
      expect(repo.verifyCalls, hasLength(1));
      expect(find.text('Champ obligatoire'), findsOneWidget);

      await tester.ensureVisible(nameField);
      await tester.enterText(nameField, 'Awa Ndiaye');
      await _tapVisible(tester, find.byKey(const Key('otp-language-wo')));
      await _tapVisible(tester, find.byKey(const Key('otp-submit')));

      expect(repo.verifyCalls, hasLength(2));
      final signUp = repo.verifyCalls.last;
      expect(signUp.code, '135790');
      expect(signUp.phone, '+221771234567');
      expect(signUp.fullName, 'Awa Ndiaye');
      expect(signUp.preferredLanguage, 'wo');
      expect(await store.readToken(), 'tok-135790');
    },
  );

  testWidgets('429 shows a friendly wait message', (tester) async {
    final repo = FakeAuthRepository(
      requestError: const ApiException(
        message: 'Too many codes requested for this phone; try later',
        code: ApiException.otpRateLimitedCode,
        statusCode: 429,
      ),
    );
    await _pumpScreen(tester, repo);
    await _requestCodeFor(tester, '771234567');

    expect(
      find.text(
        'Trop de tentatives. Merci de patienter quelques minutes avant de '
        'réessayer.',
      ),
      findsOneWidget,
    );
    // Still on the phone step.
    expect(find.byKey(const Key('otp-code')), findsNothing);
  });

  testWidgets('phone sign-in renders in Wolof', (tester) async {
    await tester.pumpWidget(
      testApp(
        const PhoneSignInScreen(),
        locale: const Locale('wo'),
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dugg ak sa telefon'), findsOneWidget);
    expect(find.text('Yeneen pexe'), findsOneWidget);
  });

  testWidgets(
      'app router: phone sign-in first, password under "Autres options"',
      (tester) async {
    final store = InMemorySecureStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(store),
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        ],
        child: const NafarApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PhoneSignInScreen), findsOneWidget);
    expect(find.text('Connexion par téléphone'), findsOneWidget);

    await _tapVisible(tester, find.byKey(const Key('other-options')));
    expect(find.text('Mot de passe'), findsOneWidget);

    await _tapVisible(tester, find.byType(BackButton));
    expect(find.byType(PhoneSignInScreen), findsOneWidget);
  });

  testWidgets('revoked token (401 invalid_token) returns to sign-in',
      (tester) async {
    final store = InMemorySecureStore();
    await store.writeToken('revoked');
    final container = ProviderContainer(
      overrides: [
        secureStoreProvider.overrideWithValue(store),
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
      ],
    );
    addTearDown(container.dispose);
    expect(await container.read(authControllerProvider.future), isTrue);

    await container.read(authControllerProvider.notifier).handleUnauthorized();

    expect(container.read(authControllerProvider).valueOrNull, isFalse);
    expect(await store.readToken(), isNull);
  });
}
