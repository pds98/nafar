import 'package:flutter/material.dart';

import '../../core/theme/tokens.dart';
import 'night_sky.dart';

/// While the session is being restored: the name on a quiet night sky.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: NafarBrand.emerald,
      body: Stack(fit: StackFit.expand, children: <Widget>[
        const NightSky(stars: 30, opacity: 0.7),
        Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: NafarMotion.of(context, const Duration(milliseconds: 900)),
            curve: Curves.easeOutCubic,
            builder: (_, v, child) => Opacity(
              opacity: v,
              child: Transform.translate(offset: Offset(0, 8 * (1 - v)), child: child),
            ),
            child: const Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Text('NAFAR',
                  style: TextStyle(
                      fontFamily: NafarTypography.displayFamily,
                      fontSize: 44,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 8,
                      color: NafarBrand.ivory)),
              SizedBox(height: NafarSpacing.md),
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2, color: NafarBrand.gold),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
