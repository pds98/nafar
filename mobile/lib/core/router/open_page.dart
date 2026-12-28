import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

extension OpenPage on BuildContext {
  /// Opens [location] from any page. Use it instead of `push` on a full-screen page (Talents,
  /// notifications, tours, a video...).
  ///
  /// Pushing a page that lives in a tab from a page that covers the tabs shows an empty page: the
  /// tabs would be there twice. In that case the app goes to the tab, with the page open in it.
  Future<void> openPage(String location) async {
    final router = GoRouter.of(this);
    final fullScreen = StatefulNavigationShell.maybeOf(this) == null;
    final target = router.configuration.findMatch(Uri.parse(location)).matches;
    if (fullScreen && target.isNotEmpty && target.last is ShellRouteMatch) {
      router.go(location);
    } else {
      await router.push<void>(location);
    }
  }
}
