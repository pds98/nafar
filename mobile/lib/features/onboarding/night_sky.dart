import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/tokens.dart';

/// Stars placed by a fixed seed, so the sky does not jump between rebuilds.
List<Offset> starPositions(int count, {int seed = 7}) {
  final rnd = math.Random(seed);
  return List<Offset>.generate(count, (_) => Offset(rnd.nextDouble(), rnd.nextDouble()));
}

/// A quiet starry sky that twinkles slowly. Still when the phone asks for reduced motion.
class NightSky extends StatefulWidget {
  const NightSky({super.key, this.stars = 40, this.opacity = 1, this.seed = 7});
  final int stars;
  final double opacity;
  final int seed;

  @override
  State<NightSky> createState() => _NightSkyState();
}

class _NightSkyState extends State<NightSky> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  late final List<Offset> _stars = starPositions(widget.stars, seed: widget.seed);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (NafarMotion.of(context, NafarMotion.breathe) == Duration.zero) {
      _t.stop();
    } else if (!_t.isAnimating) {
      unawaited(_t.repeat());
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _SkyPainter(_stars, _t, widget.opacity),
          size: Size.infinite,
        ),
      );
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.stars, this.t, this.opacity) : super(repaint: t);
  final List<Offset> stars;
  final Animation<double> t;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < stars.length; i++) {
      final phase = (t.value + i * 0.137) % 1.0;
      final glow = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi));
      final r = 0.8 + (i % 3) * 0.5;
      paint.color = NafarBrand.goldLight.withValues(alpha: (glow * opacity).clamp(0, 1));
      canvas.drawCircle(Offset(stars[i].dx * size.width, stars[i].dy * size.height * 0.6), r, paint);
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.stars != stars || old.opacity != opacity;
}

/// NAFAR Lights as a constellation: one star per light (up to [maxStars]), linked to its
/// near neighbours. Yours shines in gold. Silent; during a recitation nothing moves.
class LightsConstellation extends StatefulWidget {
  const LightsConstellation({
    super.key,
    required this.count,
    required this.mine,
    this.still = false,
    this.maxStars = 160,
    this.height = 150,
  });

  final int count;
  final bool mine;
  final bool still;
  final int maxStars;
  final double height;

  @override
  State<LightsConstellation> createState() => _LightsConstellationState();
}

class _LightsConstellationState extends State<LightsConstellation> with TickerProviderStateMixin {
  late final AnimationController _twinkle =
      AnimationController(vsync: this, duration: const Duration(seconds: 5));
  late final AnimationController _arrive =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);
  late final List<Offset> _all = starPositions(widget.maxStars, seed: 19);
  int _from = 0;

  bool get _moving => !widget.still && NafarMotion.of(context, NafarMotion.fade) != Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LightsConstellation old) {
    super.didUpdateWidget(old);
    if (widget.count > old.count && _moving) {
      _from = math.min(old.count, widget.maxStars);
      unawaited(_arrive.forward(from: 0));
    }
    _sync();
  }

  void _sync() {
    if (_moving) {
      if (!_twinkle.isAnimating) unawaited(_twinkle.repeat());
    } else {
      _twinkle.stop();
      _arrive.value = 1;
    }
  }

  @override
  void dispose() {
    _twinkle.dispose();
    _arrive.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = math.min(widget.count, widget.maxStars);
    return SizedBox(
      height: widget.height,
      child: RepaintBoundary(
        child: CustomPaint(
          key: const Key('lights-constellation'),
          painter: _ConstellationPainter(
            stars: _all.sublist(0, shown),
            from: _from,
            mine: widget.mine,
            twinkle: _twinkle,
            arrive: _arrive,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _ConstellationPainter extends CustomPainter {
  _ConstellationPainter({
    required this.stars,
    required this.from,
    required this.mine,
    required this.twinkle,
    required this.arrive,
  }) : super(repaint: Listenable.merge(<Listenable>[twinkle, arrive]));

  final List<Offset> stars;
  final int from;
  final bool mine;
  final Animation<double> twinkle;
  final Animation<double> arrive;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(int i) => Offset(8 + stars[i].dx * (size.width - 16), 8 + stars[i].dy * (size.height - 16));
    final line = Paint()
      ..color = NafarBrand.goldLight.withValues(alpha: 0.18)
      ..strokeWidth = 0.7;
    final linkDist = size.shortestSide * 0.28;
    for (var i = 1; i < stars.length; i++) {
      // Link each star to the closest earlier one: a constellation that grows with each light.
      var best = -1;
      var bestD = double.infinity;
      for (var j = 0; j < i; j++) {
        final d = (at(i) - at(j)).distance;
        if (d < bestD) {
          bestD = d;
          best = j;
        }
      }
      if (best >= 0 && bestD < linkDist) {
        final k = i >= from ? arrive.value : 1.0;
        canvas.drawLine(at(best), Offset.lerp(at(best), at(i), k)!, line);
      }
    }
    final dot = Paint();
    for (var i = 0; i < stars.length; i++) {
      final isMine = mine && i == stars.length - 1;
      final appear = i >= from ? Curves.easeOut.transform(arrive.value) : 1.0;
      final glow = 0.55 + 0.45 * math.sin((twinkle.value + i * 0.21) * 2 * math.pi);
      final r = (isMine ? 3.6 : 1.4 + (i % 3) * 0.5) * appear;
      if (isMine) {
        dot.color = NafarBrand.gold.withValues(alpha: 0.25);
        canvas.drawCircle(at(i), r * 3, dot);
      }
      dot.color = (isMine ? NafarBrand.gold : NafarBrand.ivory).withValues(alpha: (0.45 + 0.55 * glow) * appear);
      canvas.drawCircle(at(i), r, dot);
    }
  }

  @override
  bool shouldRepaint(_ConstellationPainter old) => old.stars.length != stars.length || old.mine != mine;
}
