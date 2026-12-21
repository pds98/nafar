import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../application/guide_look.dart';
import '../data/guide_3d.dart';

/// "Main droite", "Pied gauche"... for the side marker, or null when the picture has no side.
String? sideLabel(AppLocalizations l10n, BodySide? side) => switch (side) {
      BodySide.rightHand => l10n.learn3dRightHand,
      BodySide.leftHand => l10n.learn3dLeftHand,
      BodySide.rightArm => l10n.learn3dRightArm,
      BodySide.leftArm => l10n.learn3dLeftArm,
      BodySide.rightFoot => l10n.learn3dRightFoot,
      BodySide.leftFoot => l10n.learn3dLeftFoot,
      BodySide.headRight => l10n.learn3dHeadRight,
      BodySide.headLeft => l10n.learn3dHeadLeft,
      null => null,
    };

/// One 3D picture with the washed part pulsing, the movement as a back-and-forth arrow,
/// and a small body marker showing the side.
class Guide3dFrameView extends ConsumerStatefulWidget {
  const Guide3dFrameView({super.key, required this.frame});

  final Guide3dFrame frame;

  @override
  ConsumerState<Guide3dFrameView> createState() => _Guide3dFrameViewState();
}

class _Guide3dFrameViewState extends ConsumerState<Guide3dFrameView> with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  bool get _moves => widget.frame.focus != null || widget.frame.arrows.isNotEmpty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Only pictures with a movement animate, and not when the phone asks for less motion.
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_moves && !still) {
      if (!_motion.isAnimating) _motion.repeat();
    } else {
      _motion.value = 0.25;
      _motion.stop();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final label = sideLabel(context.l10n, frame.side);
    return Stack(fit: StackFit.expand, children: <Widget>[
      Image.asset(guide3dAsset(frame.image, ref.watch(guideLookProvider).dir),
          gaplessPlayback: true,
          fit: BoxFit.cover, errorBuilder: (_, __, ___) => const ColoredBox(color: NafarColors.stageSurface)),
      if (_moves)
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: MotionPainter(frame, _motion)),
          ),
        ),
      if (frame.side != null)
        Positioned(
          left: 12,
          top: 12,
          child: Container(
            key: const Key('guide3d-side-badge'),
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
            decoration: BoxDecoration(
              color: const Color(0xCC050F15),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: NafarBrand.gold.withValues(alpha: 0.6)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              SizedBox(width: 30, height: 40, child: CustomPaint(painter: SidePictoPainter(frame.side!))),
              const SizedBox(width: 8),
              Text(label!,
                  style: const TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w800, fontSize: 14)),
            ]),
          ),
        ),
    ]);
  }
}

/// Draws the pulsing ring on the part to wash and the movement arrows, with a light running along them.
class MotionPainter extends CustomPainter {
  MotionPainter(this.frame, this.t) : super(repaint: t);

  final Guide3dFrame frame;
  final Animation<double> t;

  static const _gold = NafarBrand.goldLight;

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    final focus = frame.focus;
    if (focus != null) {
      final c = Offset(focus.dx * size.width, focus.dy * size.height);
      final base = size.width * 0.07;
      for (var k = 0; k < 2; k++) {
        final p = (v + k * 0.5) % 1.0;
        canvas.drawCircle(
          c,
          base * (0.8 + p * 0.9),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = _gold.withValues(alpha: (1 - p) * 0.9),
        );
      }
    }
    for (final arrow in frame.arrows) {
      final pts = <Offset>[for (final p in arrow.points) Offset(p.dx * size.width, p.dy * size.height)];
      if (pts.length < 2) continue;
      final path = _smooth(pts);
      final glow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9
        ..strokeCap = StrokeCap.round
        ..color = _gold.withValues(alpha: 0.18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = _gold.withValues(alpha: 0.9);
      canvas.drawPath(path, glow);
      _dashed(canvas, path, line);
      final metric = path.computeMetrics().first;
      _head(canvas, metric, metric.length, forward: true);
      if (arrow.roundTrip) _head(canvas, metric, 0, forward: false);
      // The light runs to the end, and back again for a back-and-forth movement.
      final run = arrow.roundTrip ? (v < 0.5 ? v * 2 : 2 - v * 2) : v;
      final at = metric.getTangentForOffset(metric.length * Curves.easeInOut.transform(run));
      if (at != null) {
        canvas.drawCircle(
            at.position,
            9,
            Paint()
              ..color = Colors.white.withValues(alpha: 0.5)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
        canvas.drawCircle(at.position, 4.5, Paint()..color = Colors.white);
      }
    }
  }

  static Path _smooth(List<Offset> p) {
    final path = Path()..moveTo(p.first.dx, p.first.dy);
    if (p.length == 2) return path..lineTo(p.last.dx, p.last.dy);
    for (var i = 1; i < p.length - 1; i++) {
      final mid = Offset((p[i].dx + p[i + 1].dx) / 2, (p[i].dy + p[i + 1].dy) / 2);
      path.quadraticBezierTo(
          p[i].dx, p[i].dy, i == p.length - 2 ? p.last.dx : mid.dx, i == p.length - 2 ? p.last.dy : mid.dy);
    }
    return path;
  }

  static void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 10, m.length)), paint);
        d += 16;
      }
    }
  }

  static void _head(Canvas canvas, ui.PathMetric m, double at, {required bool forward}) {
    final tan = m.getTangentForOffset(at.clamp(0, m.length));
    if (tan == null) return;
    var dir = tan.vector;
    if (!forward) dir = -dir;
    final n = dir / dir.distance;
    final tip = tan.position + n * 4;
    final back = tip - n * 14;
    final perp = Offset(-n.dy, n.dx) * 8;
    final head = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(back.dx + perp.dx, back.dy + perp.dy)
      ..lineTo(back.dx - perp.dx, back.dy - perp.dy)
      ..close();
    canvas.drawPath(head, Paint()..color = _gold);
  }

  @override
  bool shouldRepaint(MotionPainter old) => old.frame != frame;
}

/// A small body seen from behind (so its right is your right), with the side in use lit in gold.
class SidePictoPainter extends CustomPainter {
  SidePictoPainter(this.side);

  final BodySide side;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final dim = Paint()
      ..color = NafarColors.onStageMuted.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.11
      ..strokeCap = StrokeCap.round;
    final lit = Paint()
      ..color = NafarBrand.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.14
      ..strokeCap = StrokeCap.round;
    final fillDim = Paint()..color = NafarColors.onStageMuted.withValues(alpha: 0.55);
    final fillLit = Paint()..color = NafarBrand.gold;

    final cx = w / 2;
    final head = side == BodySide.headRight || side == BodySide.headLeft;
    canvas.drawCircle(Offset(cx, h * 0.1), w * (head ? 0.14 : 0.12), head ? fillLit : fillDim);
    if (head) {
      // Which way the face turns: a small gold mark beside the head.
      final sx = side.isRight ? 1.0 : -1.0;
      canvas.drawLine(Offset(cx + sx * w * 0.22, h * 0.1), Offset(cx + sx * w * 0.42, h * 0.1), lit);
    }
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTRB(cx - w * 0.2, h * 0.22, cx + w * 0.2, h * 0.58), Radius.circular(w * 0.08)),
        fillDim);
    // Seen from behind: the right side is drawn on the right.
    final isRight = side.isRight;
    final arm = side == BodySide.rightArm || side == BodySide.leftArm;
    final hand = side == BodySide.rightHand || side == BodySide.leftHand;
    final foot = side == BodySide.rightFoot || side == BodySide.leftFoot;
    for (final right in <bool>[false, true]) {
      final sx = right ? 1.0 : -1.0;
      final mine = right == isRight;
      final shoulder = Offset(cx + sx * w * 0.24, h * 0.26);
      final handAt = Offset(cx + sx * w * 0.38, h * 0.56);
      canvas.drawLine(shoulder, handAt, mine && arm ? lit : dim);
      canvas.drawCircle(handAt, w * (mine && (hand || arm) ? 0.11 : 0.07), mine && (hand || arm) ? fillLit : fillDim);
      final hip = Offset(cx + sx * w * 0.1, h * 0.6);
      final ankle = Offset(cx + sx * w * 0.14, h * 0.9);
      canvas.drawLine(hip, ankle, mine && foot ? lit : dim);
      canvas.drawOval(
          Rect.fromCenter(
              center: ankle + Offset(sx * w * 0.04, h * 0.04), width: w * (mine && foot ? 0.3 : 0.2), height: h * 0.07),
          mine && foot ? fillLit : fillDim);
    }
  }

  @override
  bool shouldRepaint(SidePictoPainter old) => old.side != side;
}
