import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/l10n.dart';
import '../../core/prefs/app_prefs.dart';
import '../../core/router/routes.dart';
import '../../core/theme/tokens.dart';
import 'night_sky.dart';

class _Page {
  const _Page(this.image, this.title, this.body, this.align);
  final String image;
  final String Function(AppLocalizations) title;
  final String Function(AppLocalizations) body;
  final Alignment align;
}

final _pages = <_Page>[
  _Page('assets/images/reciter.webp', (l) => l.welcome1Title, (l) => l.welcome1Body, Alignment.center),
  _Page('assets/images/daara.webp', (l) => l.welcome2Title, (l) => l.welcome2Body, Alignment.center),
  _Page('assets/images/family.webp', (l) => l.welcome3Title, (l) => l.welcome3Body, Alignment.centerRight),
  _Page('assets/images/gathering.webp', (l) => l.welcome4Title, (l) => l.welcome4Body, Alignment.center),
];

/// First launch, before sign-in: four calm pages over slowly moving pictures.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> with SingleTickerProviderStateMixin {
  final _pager = PageController();
  late final AnimationController _drift =
      AnimationController(vsync: this, duration: const Duration(seconds: 14));
  int _index = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (NafarMotion.of(context, NafarMotion.fade) == Duration.zero) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      unawaited(_drift.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _pager.dispose();
    _drift.dispose();
    super.dispose();
  }

  Future<void> _leave(String route) async {
    await ref.read(appPrefsProvider.notifier).welcomeDone();
    if (mounted) context.go(route);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final last = _index == _pages.length - 1;
    return Scaffold(
      backgroundColor: NafarBrand.navy,
      body: Stack(fit: StackFit.expand, children: <Widget>[
        PageView.builder(
          key: const Key('welcome-pages'),
          controller: _pager,
          itemCount: _pages.length,
          onPageChanged: (i) => setState(() => _index = i),
          itemBuilder: (_, i) => _Picture(page: _pages[i], drift: _drift),
        ),
        const IgnorePointer(child: NightSky(stars: 46, opacity: 0.55)),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: NafarSpacing.gutter, vertical: NafarSpacing.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              Row(children: <Widget>[
                const Text('NAFAR',
                    style: TextStyle(
                        fontFamily: NafarTypography.displayFamily,
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 4,
                        color: NafarBrand.goldLight)),
                const Spacer(),
                if (!last)
                  TextButton(
                    key: const Key('welcome-skip'),
                    onPressed: () => _pager.animateToPage(_pages.length - 1,
                        duration: NafarMotion.of(context, const Duration(milliseconds: 500)),
                        curve: Curves.easeOutCubic),
                    child: Text(l10n.welcomeSkip, style: const TextStyle(color: NafarBrand.ivory)),
                  ),
              ]),
              const Spacer(),
              AnimatedSwitcher(
                duration: NafarMotion.of(context, const Duration(milliseconds: 450)),
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                      position: Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero).animate(a), child: child),
                ),
                child: Column(
                  key: ValueKey<int>(_index),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(_pages[_index].title(l10n),
                        style: const TextStyle(
                            fontFamily: NafarTypography.displayFamily,
                            fontSize: 38,
                            height: 1.05,
                            fontWeight: FontWeight.w700,
                            color: NafarBrand.ivory)),
                    const SizedBox(height: NafarSpacing.md),
                    Text(_pages[_index].body(l10n),
                        style: const TextStyle(fontSize: 16.5, height: 1.5, color: Color(0xE6FAF8F1))),
                  ],
                ),
              ),
              const SizedBox(height: NafarSpacing.xl),
              Row(children: <Widget>[
                for (var i = 0; i < _pages.length; i++)
                  AnimatedContainer(
                    duration: NafarMotion.of(context, const Duration(milliseconds: 300)),
                    margin: const EdgeInsetsDirectional.only(end: 6),
                    height: 6,
                    width: i == _index ? 26 : 6,
                    decoration: BoxDecoration(
                      color: i == _index ? NafarBrand.gold : const Color(0x66FAF8F1),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ]),
              const SizedBox(height: NafarSpacing.xl),
              FilledButton(
                key: const Key('welcome-start'),
                style: FilledButton.styleFrom(
                  backgroundColor: NafarBrand.gold,
                  foregroundColor: NafarBrand.navy,
                  minimumSize: const Size.fromHeight(54),
                ),
                onPressed: last
                    ? () => _leave(Routes.register)
                    : () => _pager.nextPage(
                        duration: NafarMotion.of(context, const Duration(milliseconds: 450)),
                        curve: Curves.easeOutCubic),
                child: Text(last ? l10n.welcomeStart : l10n.welcomeNext),
              ),
              const SizedBox(height: NafarSpacing.sm),
              TextButton(
                key: const Key('welcome-login'),
                onPressed: () => _leave(Routes.login),
                child: Text(l10n.welcomeHaveAccount, style: const TextStyle(color: NafarBrand.ivory)),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// A picture that drifts slowly (zoom and pan), under a dark gradient for the text.
class _Picture extends StatelessWidget {
  const _Picture({required this.page, required this.drift});
  final _Page page;
  final Animation<double> drift;

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: <Widget>[
      AnimatedBuilder(
        animation: drift,
        builder: (_, child) {
          final t = Curves.easeInOut.transform(drift.value);
          return Transform.scale(
            scale: 1.06 + 0.08 * t,
            alignment: Alignment(-0.3 + 0.6 * t, -0.2),
            child: child,
          );
        },
        child: Image.asset(page.image, fit: BoxFit.cover, alignment: page.align,
            errorBuilder: (_, __, ___) => const ColoredBox(color: NafarBrand.emerald)),
      ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: <double>[0, 0.35, 0.62, 1],
            colors: <Color>[Color(0x99081A24), Color(0x11081A24), Color(0xCC081A24), Color(0xFA081A24)],
          ),
        ),
      ),
    ]);
  }
}
