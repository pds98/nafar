import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/core/l10n/wolof_fallback.dart';
import 'package:nafar/core/prefs/app_prefs.dart';
import 'package:nafar/core/router/app_router.dart';
import 'package:nafar/core/theme/app_theme.dart';
import 'package:nafar/features/onboarding/interests_screen.dart';
import 'package:nafar/features/onboarding/night_sky.dart';
import 'package:nafar/features/onboarding/welcome_screen.dart';

import 'helpers.dart';

Future<MemoryPrefsStore> _pumpRouter(WidgetTester tester, String start, AppPrefs prefs) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = MemoryPrefsStore(prefs);
  final router = GoRouter(initialLocation: start, routes: <RouteBase>[
    GoRoute(path: Routes.welcome, builder: (_, __) => const WelcomeScreen()),
    GoRoute(path: Routes.interests, builder: (_, __) => const InterestsScreen()),
    GoRoute(path: Routes.register, builder: (_, __) => const Scaffold(body: Text('REGISTER'))),
    GoRoute(path: Routes.login, builder: (_, __) => const Scaffold(body: Text('LOGIN'))),
    GoRoute(path: Routes.home, builder: (_, __) => const Scaffold(body: Text('HOME'))),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: <Override>[prefsStoreProvider.overrideWithValue(store)],
    child: MaterialApp.router(
      theme: AppTheme.light(),
      locale: const Locale('fr'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        ...AppLocalizations.localizationsDelegates,
        ...wolofFallbackDelegates,
      ],
      routerConfig: router,
    ),
  ));
  await tester.pump(const Duration(milliseconds: 600));
  return store;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('first launch redirects', () {
    test('a new phone sees the welcome pages before sign-in', () {
      expect(authRedirect(auth: const AsyncData<bool>(false), location: Routes.feed, welcomeSeen: false),
          Routes.welcome);
      expect(authRedirect(auth: const AsyncData<bool>(false), location: Routes.welcome, welcomeSeen: false), isNull);
      expect(authRedirect(auth: const AsyncData<bool>(false), location: Routes.feed), Routes.login);
    });

    test('after the first sign-in comes the interests page, once', () {
      expect(authRedirect(auth: const AsyncData<bool>(true), location: Routes.login, interestsDone: false),
          Routes.interests);
      expect(authRedirect(auth: const AsyncData<bool>(true), location: Routes.interests, interestsDone: false),
          isNull);
      expect(authRedirect(auth: const AsyncData<bool>(true), location: Routes.welcome), Routes.home);
    });
  });

  testWidgets('welcome: four pages, skip, then sign up; remembered', (tester) async {
    final store = await _pumpRouter(tester, Routes.welcome, const AppPrefs(welcomeSeen: false, interestsDone: false));
    expect(find.text('Des voix qui touchent le cœur'), findsOneWidget);
    await tester.tap(find.byKey(const Key('welcome-start'))); // "Suivant"
    await _settle(tester);
    expect(find.text('Chaque talent a sa place'), findsOneWidget);
    await tester.tap(find.byKey(const Key('welcome-skip')));
    await _settle(tester);
    expect(find.text('Les grandes soirées, sans bousculade'), findsOneWidget);
    expect(find.byKey(const Key('welcome-skip')), findsNothing);
    await tester.tap(find.byKey(const Key('welcome-start'))); // "Commencer"
    await _settle(tester);
    expect(find.text('REGISTER'), findsOneWidget);
    expect(store.read().welcomeSeen, isTrue);
    expect(store.read().interestsDone, isFalse);
  });

  testWidgets('welcome: "I already have an account" goes to sign-in', (tester) async {
    await _pumpRouter(tester, Routes.welcome, const AppPrefs(welcomeSeen: false));
    await tester.tap(find.byKey(const Key('welcome-login')));
    await _settle(tester);
    expect(find.text('LOGIN'), findsOneWidget);
  });

  testWidgets('interests: reading and likes are saved, then home', (tester) async {
    final store = await _pumpRouter(tester, Routes.interests, const AppPrefs(interestsDone: false));
    expect(find.text("Qu'est-ce qui vous touche ?"), findsOneWidget);
    await tester.tap(find.text('Warsh'));
    await tester.tap(find.byKey(const Key('interest-young')));
    await tester.tap(find.byKey(const Key('interest-live')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('interests-save')));
    await tester.tap(find.byKey(const Key('interests-save')));
    await _settle(tester);
    expect(find.text('HOME'), findsOneWidget);
    final p = store.read();
    expect(p.interestsDone, isTrue);
    expect(p.riwaya, 'warsh');
    expect(p.interests, <String>{Interest.young, Interest.live});
  });

  testWidgets('lights constellation: one star per light, still during the recitation', (tester) async {
    await tester.pumpWidget(testApp(const Scaffold(
      body: LightsConstellation(count: 12, mine: true, still: true),
    )));
    await tester.pump();
    expect(find.byKey(const Key('lights-constellation')), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
