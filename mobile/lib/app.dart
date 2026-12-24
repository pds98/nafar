import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/l10n/l10n.dart';
import 'core/l10n/locale_controller.dart';
import 'core/l10n/wolof_fallback.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/watch/presentation/on_air_bubble.dart';

class NafarApp extends ConsumerWidget {
  const NafarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final locale = ref.watch(localeControllerProvider);

    return MaterialApp.router(
      title: 'NAFAR',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      // Keep lesson controls legible on their light background, regardless of the OS.
      themeMode: ThemeMode.light,
      themeAnimationDuration: (MediaQuery.maybeOf(context)?.disableAnimations ?? false) ? Duration.zero : kThemeAnimationDuration,
      routerConfig: router,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        ...AppLocalizations.localizationsDelegates,
        ...wolofFallbackDelegates,
      ],
      builder: (context, child) => NafarDirectionality(
        locale: locale,
        // While I am live and the live is not on screen: my small floating picture.
        child: OnAirLayer(
          navigatorKey: router.routerDelegate.navigatorKey,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// Forces the text direction from the selected locale (RTL for Arabic),
/// independently of which framework delegates support that locale.
class NafarDirectionality extends StatelessWidget {
  const NafarDirectionality({
    super.key,
    required this.locale,
    required this.child,
  });

  final Locale locale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: textDirectionFor(locale),
      child: child,
    );
  }
}
