import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nafar/core/router/open_page.dart';

/// Two tabs, a page inside the second one, and full-screen pages over the tabs (like Talents).
GoRouter _router() {
  final root = GlobalKey<NavigatorState>();
  Widget page(String name, {String? to}) => Scaffold(
        body: Builder(
          builder: (context) => Column(children: <Widget>[
            Text('page $name'),
            if (to != null) TextButton(onPressed: () => context.openPage(to), child: Text('open $to')),
          ]),
        ),
      );
  return GoRouter(navigatorKey: root, initialLocation: '/a', routes: <RouteBase>[
    StatefulShellRoute.indexedStack(
      builder: (_, __, shell) => shell,
      branches: <StatefulShellBranch>[
        StatefulShellBranch(routes: <RouteBase>[
          GoRoute(path: '/a', builder: (_, __) => page('a', to: '/a/full'), routes: <RouteBase>[
            GoRoute(path: 'full', parentNavigatorKey: root, builder: (_, __) => page('full', to: '/b/inside')),
            GoRoute(path: 'full2', parentNavigatorKey: root, builder: (_, __) => page('full2')),
          ]),
        ]),
        StatefulShellBranch(routes: <RouteBase>[
          GoRoute(path: '/b', builder: (_, __) => page('b'), routes: <RouteBase>[
            GoRoute(path: 'inside', builder: (_, __) => page('inside', to: '/a/full2')),
          ]),
        ]),
      ],
    ),
  ]);
}

void main() {
  testWidgets('a page of another tab opens from a full-screen page, never an empty page', (tester) async {
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.text('open /a/full'));
    await tester.pumpAndSettle();
    expect(find.text('page full'), findsOneWidget);

    await tester.tap(find.text('open /b/inside'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('page inside'), findsOneWidget);
    expect(find.text('page full'), findsNothing);

    // from inside a tab, a full-screen page still opens on top, and back returns to where we were
    await tester.tap(find.text('open /a/full2'));
    await tester.pumpAndSettle();
    expect(find.text('page full2'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('page inside'), findsOneWidget);
  });
}
