import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/router/open_page.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../application/guide_look.dart';
import '../application/learn_controllers.dart';
import '../data/declination.dart';
import '../data/qibla.dart';
import 'guide_look_sheet.dart';

/// Qibla direction: a 3D figure stands on a compass ring and turns towards Mecca as the phone turns.
/// Straight ahead you see him from behind, as if you prayed behind him.
class QiblaScreen extends ConsumerStatefulWidget {
  const QiblaScreen({super.key});

  @override
  ConsumerState<QiblaScreen> createState() => _QiblaScreenState();
}

class _QiblaScreenState extends ConsumerState<QiblaScreen> with TickerProviderStateMixin {
  StreamSubscription<double?>? _headingSub;
  StreamSubscription<(double, double)>? _tiltSub;
  Timer? _noCompass;

  /// Phone heading in degrees from north; null until the compass answers.
  double? _heading;
  bool _manual = false;
  double _manualHeading = 0;
  (double, double) _tilt = (0, 0);
  bool _wasAligned = false;

  /// The phone's own position, when it gives one (else the prayer-times city).
  ({double lat, double lng})? _here;

  /// iPhone Safari: the compass needs one tap from the person first.
  bool _askTap = false;

  late final AnimationController _idle = AnimationController(vsync: this, duration: const Duration(seconds: 4))
    ..repeat(reverse: true);

  /// Twinkle of the light that wraps the figure once he faces the Kaaba (runs only then).
  late final AnimationController _shine = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void initState() {
    super.initState();
    final sensors = ref.read(phoneSensorsProvider);
    sensors.position().then((p) {
      if (mounted && p != null) setState(() => _here = p);
    }, onError: (Object _) {});
    _tiltSub = sensors.tilt().listen((t) {
      if (!mounted) return;
      setState(() => _tilt = (_tilt.$1 * 0.8 + t.$1 * 0.2, _tilt.$2 * 0.8 + t.$2 * 0.2));
    }, onError: (Object _) {});
    if (sensors.needsCompassTap) {
      _askTap = true;
    } else {
      _startCompass();
    }
  }

  Future<void> _enableCompass() async {
    final ok = await ref.read(phoneSensorsProvider).requestCompass();
    if (!mounted) return;
    setState(() {
      _askTap = false;
      if (!ok) _manual = true;
    });
    if (ok) _startCompass();
  }

  void _startCompass() {
    final sensors = ref.read(phoneSensorsProvider);
    _headingSub?.cancel();
    _headingSub = sensors.headings().listen((h) {
      if (!mounted) return;
      if (h == null) {
        setState(() => _manual = true);
        return;
      }
      _noCompass?.cancel();
      setState(() {
        _manual = false;
        _heading = _heading == null ? h : smoothAngle(_heading!, h, 0.25);
      });
    }, onError: (Object _) {
      if (mounted) setState(() => _manual = true);
    });
    // No reading after a moment (a computer, a phone without compass): turn by hand.
    _noCompass?.cancel();
    _noCompass = Timer(const Duration(seconds: 3), () {
      if (mounted && _heading == null) setState(() => _manual = true);
    });
  }

  @override
  void dispose() {
    _headingSub?.cancel();
    _tiltSub?.cancel();
    _noCompass?.cancel();
    _idle.dispose();
    _shine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final city = ref.watch(prayerCityProvider);
    final at = _here ?? (lat: city.lat, lng: city.lng);
    final qibla = qiblaBearing(at.lat, at.lng);
    final km = kaabaDistanceKm(at.lat, at.lng).round();
    final fromTrueNorth =
        ref.read(phoneSensorsProvider).magneticNorth ? magneticDeclination(at.lat, at.lng) : 0.0;
    final heading = _manual ? _manualHeading : (_heading ?? 0) + fromTrueNorth;
    final relative = norm180(qibla - heading);
    final aligned = !_askTap && (_manual || _heading != null) && relative.abs() <= 5;
    if (aligned && !_wasAligned) {
      HapticFeedback.mediumImpact();
      _shine.repeat();
    } else if (!aligned && _wasAligned) {
      _shine.stop();
    }
    _wasAligned = aligned;

    final status = _askTap
        ? l10n.qiblaEnableHint
        : aligned
        ? l10n.qiblaAligned
        : relative < 0
            ? l10n.qiblaTurnLeft(relative.abs().round())
            : l10n.qiblaTurnRight(relative.round());

    return Scaffold(
      backgroundColor: NafarColors.stage,
      appBar: AppBar(
        backgroundColor: NafarColors.stage,
        foregroundColor: NafarColors.onStage,
        title: Text(l10n.qiblaTitle, style: const TextStyle(color: NafarColors.onStage)),
        actions: const <Widget>[GuideLookButton()],
      ),
      body: SafeArea(
        child: Column(children: <Widget>[
          Expanded(
            child: GestureDetector(
              key: const Key('qibla-stage'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate:
                  _manual ? (d) => setState(() => _manualHeading = norm360(_manualHeading - d.delta.dx * 0.6)) : null,
              child: AnimatedBuilder(
                animation: Listenable.merge(<Listenable>[_idle, _shine]),
                builder: (context, _) => _Stage(
                  heading: heading,
                  qibla: qibla,
                  relative: relative,
                  aligned: aligned,
                  tilt: _tilt,
                  idle: Curves.easeInOut.transform(_idle.value),
                  shine: _shine.value,
                  dir: ref.watch(guideLookProvider).dir,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(NafarSpacing.gutter, 0, NafarSpacing.gutter, NafarSpacing.md),
            child: Column(children: <Widget>[
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 250),
                style: TextStyle(
                  fontFamily: NafarTypography.fontFamily,
                  fontFamilyFallback: NafarTypography.fontFamilyFallback,
                  color: aligned ? NafarBrand.goldLight : NafarColors.onStage,
                  fontWeight: FontWeight.w800,
                  fontSize: aligned ? 24 : 20,
                ),
                child: Text(status, key: const Key('qibla-status'), textAlign: TextAlign.center),
              ),
              const SizedBox(height: NafarSpacing.xs),
              Text('${l10n.qiblaBearing(qibla.round())} · ${l10n.qiblaDistance(_thousands(km))}',
                  key: const Key('qibla-bearing'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: NafarColors.onStageMuted)),
              if (_askTap) ...<Widget>[
                const SizedBox(height: NafarSpacing.sm),
                FilledButton.icon(
                  key: const Key('qibla-enable'),
                  style: FilledButton.styleFrom(backgroundColor: NafarBrand.gold, foregroundColor: NafarBrand.navy),
                  onPressed: _enableCompass,
                  icon: const Icon(Icons.explore),
                  label: Text(l10n.qiblaEnable),
                ),
              ],
              const SizedBox(height: NafarSpacing.sm),
              Text(_manual ? l10n.qiblaNoSensor : '${l10n.qiblaHold} ${l10n.qiblaCalibrate}',
                  key: Key(_manual ? 'qibla-manual' : 'qibla-hint'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: NafarColors.onStageMuted, fontSize: 12, height: 1.4)),
              const SizedBox(height: NafarSpacing.sm),
              TextButton.icon(
                key: const Key('qibla-city'),
                style: TextButton.styleFrom(foregroundColor: NafarBrand.goldLight),
                onPressed: () => context.openPage(Routes.learnTimes),
                icon: const Icon(Icons.place_outlined, size: 18),
                label: Text(_here != null ? l10n.qiblaFromHere : '${l10n.qiblaFrom(city.name)} · ${l10n.qiblaChangeCity}'),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  static String _thousands(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write('\u202F');
      b.write(s[i]);
    }
    return b.toString();
  }
}

class _Stage extends StatelessWidget {
  const _Stage({
    required this.heading,
    required this.qibla,
    required this.relative,
    required this.aligned,
    required this.tilt,
    required this.idle,
    required this.shine,
    required this.dir,
  });

  final double heading;
  final double qibla;
  final double relative;
  final bool aligned;
  final (double, double) tilt;
  final double idle;

  /// 0..1, loops while [aligned]: drives the twinkle of the light around the figure.
  final double shine;
  final String dir;

  @override
  Widget build(BuildContext context) {
    final (a, b, mix) = qiblaFrameFor(relative);
    // When he faces the Kaaba the figure lights up: a golden aura with rays behind him, a glowing
    // outline, a warm light on him and sparkles around. It fades in and out.
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: aligned ? 1 : 0),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOut,
      builder: (context, lit, _) => _build(a, b, mix, lit),
    );
  }

  Widget _build(int a, int b, double mix, double lit) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      final figureH = math.min(h * 0.82, w * 1.4);
      final figureW = figureH * 300 / 540;
      // The figure follows the phone's tilt a little, so he feels present in the room.
      final dx = tilt.$1 * w * 0.04;
      final dy = tilt.$2 * h * 0.015;
      return Stack(alignment: Alignment.center, children: <Widget>[
        Positioned.fill(
          child: CustomPaint(
            painter: _RingPainter(heading: heading, qibla: qibla, aligned: aligned, glow: idle),
          ),
        ),
        Positioned(
          left: (w - figureW) / 2 + dx,
          top: h * 0.02 + dy - idle * 3,
          width: figureW,
          height: figureH,
          child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: <Widget>[
            if (lit > 0.01) ...<Widget>[
              Positioned.fill(
                left: -figureW * 0.5,
                right: -figureW * 0.5,
                child: CustomPaint(key: const Key('qibla-glow'), painter: _AuraPainter(lit: lit, shine: shine)),
              ),
              // Glowing outline: the figure's own shape, golden and blurred, behind him.
              Opacity(
                opacity: (lit * (0.75 + 0.25 * math.sin(shine * 2 * math.pi))).clamp(0, 1),
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: Image.asset(qiblaFrameAsset(a, dir),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      color: NafarBrand.goldLight,
                      colorBlendMode: BlendMode.srcIn),
                ),
              ),
            ],
            Image.asset(qiblaFrameAsset(a, dir), key: Key('qibla-frame-$a'), fit: BoxFit.contain, gaplessPlayback: true),
            Opacity(
              opacity: mix,
              child: Image.asset(qiblaFrameAsset(b, dir), fit: BoxFit.contain, gaplessPlayback: true),
            ),
            if (lit > 0.01) ...<Widget>[
              // A warm light falls on him.
              Image.asset(qiblaFrameAsset(a, dir),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  color: NafarBrand.goldLight.withValues(alpha: 0.22 * lit),
                  colorBlendMode: BlendMode.srcATop),
              Positioned.fill(
                left: -figureW * 0.4,
                right: -figureW * 0.4,
                child: IgnorePointer(child: CustomPaint(painter: _SparklePainter(lit: lit, shine: shine))),
              ),
            ],
          ]),
        ),
      ]);
    });
  }
}

/// Golden light behind the figure once aligned: a soft halo and slowly turning rays.
class _AuraPainter extends CustomPainter {
  _AuraPainter({required this.lit, required this.shine});

  final double lit;
  final double shine;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.42);
    final r = size.height * 0.55;
    final pulse = 0.85 + 0.15 * math.sin(shine * 2 * math.pi);
    canvas.drawCircle(
        c,
        r * pulse,
        Paint()
          ..shader = RadialGradient(colors: <Color>[
            NafarBrand.goldLight.withValues(alpha: 0.55 * lit),
            NafarBrand.gold.withValues(alpha: 0.22 * lit),
            Colors.transparent,
          ], stops: const <double>[0, 0.45, 1])
              .createShader(Rect.fromCircle(center: c, radius: r * pulse)));
    final ray = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6)
      ..color = NafarBrand.goldLight.withValues(alpha: 0.18 * lit);
    const rays = 12;
    final turn = shine * 2 * math.pi / rays;
    for (var i = 0; i < rays; i++) {
      final a = i * 2 * math.pi / rays + turn;
      final p = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(c.dx + math.cos(a - 0.06) * r * 1.15, c.dy + math.sin(a - 0.06) * r * 1.15)
        ..lineTo(c.dx + math.cos(a + 0.06) * r * 1.15, c.dy + math.sin(a + 0.06) * r * 1.15)
        ..close();
      canvas.drawPath(p, ray);
    }
  }

  @override
  bool shouldRepaint(_AuraPainter old) => old.lit != lit || old.shine != shine;
}

/// Small stars that twinkle and rise around the lit figure.
class _SparklePainter extends CustomPainter {
  _SparklePainter({required this.lit, required this.shine});

  final double lit;
  final double shine;

  static final _seeds = List<(double, double, double)>.generate(18, (i) {
    final r = math.Random(i * 7919 + 13);
    return (r.nextDouble(), r.nextDouble(), r.nextDouble());
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final (x, y, phase) in _seeds) {
      final t = (shine + phase) % 1;
      final twinkle = math.sin(t * math.pi);
      final p = Offset(size.width * (0.08 + x * 0.84), size.height * (0.9 - ((y + t * 0.25) % 1) * 0.85));
      final s = 2 + twinkle * 4;
      final paint = Paint()..color = Colors.white.withValues(alpha: 0.85 * lit * twinkle);
      canvas.drawCircle(p, s * 0.45, paint);
      final line = Paint()
        ..strokeWidth = 1.2
        ..color = NafarBrand.goldLight.withValues(alpha: 0.9 * lit * twinkle);
      canvas.drawLine(p - Offset(s * 1.6, 0), p + Offset(s * 1.6, 0), line);
      canvas.drawLine(p - Offset(0, s * 1.6), p + Offset(0, s * 1.6), line);
    }
  }

  @override
  bool shouldRepaint(_SparklePainter old) => old.lit != lit || old.shine != shine;
}

/// The floor: a compass ring in perspective that turns with the phone, north marked,
/// and a golden path from the figure to Mecca.
class _RingPainter extends CustomPainter {
  _RingPainter({required this.heading, required this.qibla, required this.aligned, required this.glow});

  final double heading;
  final double qibla;
  final bool aligned;
  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.80);
    final rx = math.min(size.width * 0.44, size.height * 0.5);
    final ry = rx * 0.32;
    Offset at(double bearing, double scale) {
      // Screen angle: 0 = away from you (up on the floor), clockwise.
      final a = (bearing - heading) * math.pi / 180;
      return Offset(c.dx + math.sin(a) * rx * scale, c.dy - math.cos(a) * ry * scale);
    }

    final rect = Rect.fromCenter(center: c, width: rx * 2, height: ry * 2);
    canvas.drawOval(
        rect.inflate(18),
        Paint()
          ..shader = RadialGradient(colors: <Color>[
            (aligned ? NafarBrand.gold : NafarBrand.emerald2).withValues(alpha: 0.35 + glow * 0.15),
            Colors.transparent,
          ]).createShader(rect.inflate(18)));
    canvas.drawOval(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFF5FD3B0).withValues(alpha: 0.55));
    canvas.drawOval(
        Rect.fromCenter(center: c, width: rx * 1.4, height: ry * 1.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xFF5FD3B0).withValues(alpha: 0.25));
    for (var d = 0; d < 360; d += 15) {
      final major = d % 90 == 0;
      canvas.drawLine(
          at(d.toDouble(), major ? 0.86 : 0.92),
          at(d.toDouble(), 1),
          Paint()
            ..strokeWidth = major ? 2 : 1
            ..color = NafarColors.onStageMuted.withValues(alpha: major ? 0.8 : 0.4));
    }
    final n = at(0, 1.16);
    final tp = TextPainter(
      text: const TextSpan(
          text: 'N', style: TextStyle(color: NafarColors.onStage, fontWeight: FontWeight.w800, fontSize: 13)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, n - Offset(tp.width / 2, tp.height / 2));

    // Golden path to Mecca, then the Kaaba marker on the ring.
    final k = at(qibla, 1);
    final path = Paint()
      ..strokeWidth = aligned ? 5 : 3
      ..strokeCap = StrokeCap.round
      ..color = NafarBrand.gold.withValues(alpha: aligned ? 1 : 0.8);
    canvas.drawLine(c, k, path);
    canvas.drawCircle(
        k,
        13 + glow * 3,
        Paint()
          ..color = NafarBrand.gold.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    final cube = Rect.fromCenter(center: k, width: 16, height: 16);
    canvas.drawRRect(RRect.fromRectAndRadius(cube, const Radius.circular(2)), Paint()..color = const Color(0xFF111111));
    canvas.drawRect(Rect.fromLTWH(cube.left, cube.top + 4, cube.width, 3), Paint()..color = NafarBrand.gold);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.heading != heading || old.qibla != qibla || old.aligned != aligned || old.glow != glow;
}
