import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';

/// NAFAR's answer to the hearts of TikTok or Twitch: each tap on the screen sends small
/// lights that rise and twinkle over the picture, for everyone in the live. Silent; the total is
/// in [LightCount]. During a recitation they only glow softly in place (no movement).
class LiveLights extends StatefulWidget {
  const LiveLights({super.key, this.calm = false});

  /// A recitation is on: soft glows that stay still, nothing flies.
  final bool calm;

  @override
  State<LiveLights> createState() => LiveLightsState();
}

class _Light {
  _Light({
    required this.born,
    required this.x,
    required this.drift,
    required this.size,
    required this.color,
    required this.life,
    required this.mine,
    required this.phase,
    this.y,
  });

  final double? y; // 0..1 of the height, under the finger; null: from the bottom
  final Duration born;
  final double x; // 0..1 of the width, where it starts
  final double drift; // sideways sway, px
  final double size;
  final Color color;
  final Duration life;
  final bool mine;
  final double phase;
}

const _colors = <Color>[
  NafarBrand.gold,
  NafarBrand.goldLight,
  Color(0xFFFFF4D6),
  Color(0xFFFFE08A),
  Color(0xFFBFE8FF),
  Color(0xFFFFD1E8),
];

class LiveLightsState extends State<LiveLights> with SingleTickerProviderStateMixin {
  static const maxLights = 60;

  final _rand = math.Random();
  final _lights = <_Light>[];
  late final Ticker _ticker = createTicker(_onTick);
  Duration _now = Duration.zero;

  /// How many lights are on screen (tests).
  int get showing => _lights.length;

  /// Sends [count] lights: mine rise from under my finger ([at]), others' from the bottom of the
  /// screen, spread out.
  void burst(int count, {bool mine = false, Offset? at}) {
    if (!mounted || count <= 0) return;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final box = context.size ?? Size.zero;
    final from = at == null || box.isEmpty ? null : Offset(at.dx / box.width, at.dy / box.height);
    final n = math.min(count, widget.calm ? 3 : 14);
    for (var i = 0; i < n && _lights.length < maxLights; i++) {
      _lights.add(_Light(
        born: _now + Duration(milliseconds: i * (mine ? 60 : 140)),
        x: from != null ? from.dx + (_rand.nextDouble() - 0.5) * 0.08 : 0.1 + _rand.nextDouble() * 0.8,
        y: from?.dy,
        drift: (_rand.nextDouble() - 0.5) * 60,
        size: (mine ? 13 : 9) + _rand.nextDouble() * 9,
        color: _colors[_rand.nextInt(_colors.length)],
        life: Duration(milliseconds: reduce ? 900 : (widget.calm ? 1800 : 2200 + _rand.nextInt(900))),
        mine: mine,
        phase: _rand.nextDouble() * math.pi * 2,
      ));
    }
    if (!_ticker.isActive) _ticker.start();
    setState(() {});
  }

  void _onTick(Duration elapsed) {
    _now = elapsed;
    _lights.removeWhere((l) => elapsed - l.born > l.life);
    if (_lights.isEmpty) {
      _ticker.stop();
      _now = Duration.zero; // the ticker restarts from zero
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = widget.calm || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    return IgnorePointer(
      child: CustomPaint(
        key: const Key('live-lights'),
        painter: _LightsPainter(List<_Light>.of(_lights), _now, still),
        size: Size.infinite,
      ),
    );
  }
}

class _LightsPainter extends CustomPainter {
  _LightsPainter(this.lights, this.now, this.still);

  final List<_Light> lights;
  final Duration now;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    for (final l in lights) {
      final age = (now - l.born).inMicroseconds / l.life.inMicroseconds;
      if (age < 0 || age > 1) continue;
      // fade in fast, out slowly; twinkle
      final fade = age < 0.12 ? age / 0.12 : 1 - math.pow((age - 0.12) / 0.88, 2).toDouble();
      final twinkle = still ? 1.0 : 0.75 + 0.25 * math.sin(age * 18 + l.phase);
      final alpha = (fade * twinkle).clamp(0.0, 1.0);
      final startY = size.height * (l.y ?? 0.92);
      final rise = still ? 0.0 : size.height * 0.55 * Curves.easeOut.transform(age);
      final x = size.width * l.x + (still ? 0 : l.drift * math.sin(age * math.pi * 1.6 + l.phase));
      final y = still ? size.height * (l.y ?? 0.35 + 0.4 * (l.phase / (math.pi * 2))) : startY - rise;
      final r = l.size * (still ? 1 : (0.7 + 0.5 * Curves.easeOutBack.transform(math.min(1, age * 3))));
      final c = Offset(x, y);
      // halo
      canvas.drawCircle(
          c,
          r * 1.5,
          Paint()
            ..color = l.color.withValues(alpha: 0.45 * alpha)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 1.1));
      canvas.drawCircle(
          c,
          r * 0.55,
          Paint()
            ..color = l.color.withValues(alpha: 0.6 * alpha)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.35));
      // a slim four-point twinkle
      final star = Path();
      final inner = r * 0.12;
      for (var i = 0; i < 8; i++) {
        final a = -math.pi / 2 + i * math.pi / 4 + (still ? 0 : age * 0.8);
        final rr = i.isEven ? r : inner;
        final p = c + Offset(math.cos(a) * rr, math.sin(a) * rr);
        i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
      }
      star.close();
      canvas.drawPath(star, Paint()..color = l.color.withValues(alpha: alpha));
      canvas.drawCircle(c, r * 0.2, Paint()..color = Colors.white.withValues(alpha: alpha));
    }
  }

  @override
  bool shouldRepaint(_LightsPainter old) => true;
}

/// How many lights this live has received, like the hearts and their number on TikTok. The total
/// only: never who sent them, never a ranking. It swells a little when it grows, except during a
/// recitation, when nothing moves.
class LightCount extends StatelessWidget {
  const LightCount(this.count, {super.key = const Key('live-light-count'), this.calm = false});

  final int count;
  final bool calm;

  @override
  Widget build(BuildContext context) {
    final still = calm || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    final l10n = context.l10n;
    Widget icon(double scale) =>
        Transform.scale(scale: scale, child: const Icon(Icons.auto_awesome, size: 18, color: NafarBrand.gold));
    return Semantics(
      label: '$count ${l10n.liveLightsReceived}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: const Color(0x66081A24), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          if (still)
            icon(1)
          else
            TweenAnimationBuilder<double>(
              key: ValueKey<int>(count),
              tween: Tween<double>(begin: count == 0 ? 1 : 1.35, end: 1),
              duration: const Duration(milliseconds: 260),
              builder: (_, scale, __) => icon(scale),
            ),
          const SizedBox(width: 6),
          Text(compactCount(count),
              style: const TextStyle(
                  color: NafarBrand.ivory,
                  fontWeight: FontWeight.w800,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()])),
        ]),
      ),
    );
  }
}

/// 950, 1.2 k, 3.4 M.
String compactCount(int n) => n >= 1000000
    ? '${(n / 1000000).toStringAsFixed(1)} M'
    : n >= 1000
        ? '${(n / 1000).toStringAsFixed(1)} k'
        : '$n';
