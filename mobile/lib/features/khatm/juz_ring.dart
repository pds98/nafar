import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The leather tells who reads: emerald is mine, burgundy someone else's, midnight blue is read.
enum JuzTone { mine, other, read }

/// Photographs of one real 3D volume (modelled and lit in Blender, leather from Higgsfield), taken
/// every 8 degrees. Between two photographs the picture itself is turned, so it moves smoothly.
/// The camera stands 7 units away; the volume is 1.5 x 2 x 0.36.
const _step = 8, _far = 64;
const _dist = 7.0, _half = 1.18, _front = 0.18, _aspect = 480 / 560;

/// Projects the front cover (x to the right, y down, in units) seen at angle [a] onto a picture
/// [h] high, centred on zero.
Matrix4 _cover(double a, double h) {
  final k = h / 2 / _half, c = math.cos(a), s = math.sin(a);
  return Matrix4(
    k * c, 0, 0, s / _dist, //
    0, k, 0, 0, //
    0, 0, 1, 0, //
    k * _front * s, 0, 0, 1 - _front * c / _dist,
  );
}

class JuzVolume extends StatelessWidget {
  const JuzVolume({super.key, required this.n, required this.tone, required this.degrees, required this.height});
  final int n;
  final JuzTone tone;
  final double degrees, height;

  static String asset(JuzTone tone, int a) => 'assets/images/juz/${tone.name}_$a.webp';

  @override
  Widget build(BuildContext context) {
    final deg = degrees.clamp(-_far.toDouble(), _far.toDouble());
    final shot = (deg / _step).round() * _step;
    final a = deg * math.pi / 180, a0 = shot * math.pi / 180;
    final size = Size(height * _aspect, height);
    return SizedBox.fromSize(
      size: size,
      child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: <Widget>[
        Transform(
          alignment: Alignment.center,
          transform: _cover(a, height).multiplied(Matrix4.inverted(_cover(a0, height))),
          child: Image.asset(asset(tone, shot),
              width: size.width, height: size.height, fit: BoxFit.fill, gaplessPlayback: true),
        ),
        // The number, gilded on the empty medallion, in the exact perspective of the cover.
        // Drawn 100 px to one unit, then brought back.
        Transform(
          alignment: Alignment.center,
          transform: _cover(a, height).multiplied(Matrix4.diagonal3Values(.01, .01, 1)),
          child: OverflowBox(
            maxWidth: 60,
            maxHeight: 60,
            child: SizedBox(width: 60, height: 60, child: Center(child: _Gilded('$n'))),
          ),
        ),
      ]),
    );
  }
}

class _Gilded extends StatelessWidget {
  const _Gilded(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
        fontFamily: 'Cormorant', fontWeight: FontWeight.w700, fontSize: 40, height: 1,
        fontFeatures: <FontFeature>[FontFeature.liningFigures()]);
    return ExcludeSemantics(
      child: Stack(children: <Widget>[
        Text(text, textScaler: TextScaler.noScaling, style: style.copyWith(shadows: const <Shadow>[
          Shadow(color: Color(0xCC000000), offset: Offset(0, -.9), blurRadius: 1),
          Shadow(color: Color(0x55FFE9B8), offset: Offset(0, .9), blurRadius: .6),
        ], color: const Color(0xFF6B4A17))),
        ShaderMask(
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFFFFE7AE), Color(0xFFD9A84E), Color(0xFFA97325), Color(0xFFF0CB7C)],
            stops: <double>[0, .4, .7, 1],
          ).createShader(r),
          child: Text(text, textScaler: TextScaler.noScaling, style: style.copyWith(color: Colors.white)),
        ),
      ]),
    );
  }
}

/// The 30 volumes standing in a half circle on the table. A finger turns them.
class JuzRing extends StatefulWidget {
  const JuzRing({super.key, required this.tones, required this.selected, required this.onSelect, required this.onOpen,
      required this.labels});
  final List<JuzTone> tones;

  /// What a screen reader says for each volume.
  final List<String> labels;

  /// From 0 to 29.
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpen;

  @override
  State<JuzRing> createState() => _JuzRingState();
}

class _JuzRingState extends State<JuzRing> with SingleTickerProviderStateMixin {
  late final AnimationController _pos = AnimationController.unbounded(vsync: this, value: widget.selected.toDouble());
  bool _warm = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_warm) return;
    _warm = true;
    for (final t in JuzTone.values) {
      if (!widget.tones.contains(t)) continue;
      for (var a = -_far; a <= _far; a += _step) {
        precacheImage(AssetImage(JuzVolume.asset(t, a)), context);
      }
    }
  }

  @override
  void didUpdateWidget(JuzRing old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected && _pos.value.round() != widget.selected) _go(widget.selected);
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  void _go(int i) {
    final to = i.clamp(0, widget.tones.length - 1);
    if (MediaQuery.disableAnimationsOf(context)) {
      _pos.value = to.toDouble();
    } else {
      final far = (to - _pos.value).abs();
      _pos.animateTo(to.toDouble(),
          duration: Duration(milliseconds: (420 + 60 * far).clamp(420, 1300).round()), curve: Curves.easeOutCubic);
    }
    if (to != widget.selected) widget.onSelect(to);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final h = box.maxHeight, w = box.maxWidth;
        final size = math.min(h * .86, w * .76);
        final gap = size * .60;
        // The next juz is on the reading side.
        final way = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
        return Semantics(
          value: widget.labels[widget.selected],
          increasedValue: widget.selected < 29 ? widget.labels[widget.selected + 1] : null,
          decreasedValue: widget.selected > 0 ? widget.labels[widget.selected - 1] : null,
          onIncrease: widget.selected < 29 ? () => _go(widget.selected + 1) : null,
          onDecrease: widget.selected > 0 ? () => _go(widget.selected - 1) : null,
          child: GestureDetector(
            key: const Key('juz-ring'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (d) =>
                _pos.value = (_pos.value - way * d.delta.dx / gap).clamp(-.35, widget.tones.length - .65),
            onHorizontalDragEnd: (d) => _go((_pos.value - way * (d.primaryVelocity ?? 0) / gap * .22).round()),
            onTapUp: (d) {
              final off = (d.localPosition.dx - w / 2) / gap * way;
              off.abs() < .55 ? widget.onOpen() : _go((_pos.value + (off.sign * math.max(1, off.abs()))).round());
            },
            child: AnimatedBuilder(
              animation: _pos,
              builder: (context, _) {
                final p = _pos.value;
                final near = <int>[
                  for (var i = math.max(0, (p - 3.4).floor()); i <= math.min(widget.tones.length - 1, (p + 3.4).ceil()); i++) i,
                ]..sort((a, b) => (b - p).abs().compareTo((a - p).abs()));
                return Stack(clipBehavior: Clip.none, children: <Widget>[
                  for (final i in near) _standing(i, (i - p) * way, size, gap, w, h),
                ]);
              },
            ),
          ),
        );
      });

  Widget _standing(int i, double d, double size, double gap, double w, double h) {
    final far = d.abs(), side = d.sign;
    final t = math.min(far, 1.0);
    // The nearest volume steps forward; the others stand further back, turned towards the middle.
    final scale = 1 - .30 * Curves.easeOut.transform(t) - .055 * math.max(0, far - 1);
    final x = side * gap * (.86 * t + .52 * math.max(0, far - 1));
    final degrees = d == 0 ? 0.0 : -side * (46 * Curves.easeOut.transform(t) + 7 * math.max(0, far - 1)) + 0.0;
    final height = size * scale;
    final base = h * .985 - (1 - scale) * h * .30;
    final fade = (1 - (far - 2.6)).clamp(0.0, 1.0);
    final dark = (.16 * t + .16 * math.max(0, far - 1)).clamp(0.0, .6);
    final volume = JuzVolume(n: i + 1, tone: widget.tones[i], degrees: degrees, height: height);
    return Positioned(
      key: ValueKey<int>(i),
      left: w / 2 + x - height * _aspect / 2,
      top: base - height * .95,
      width: height * _aspect,
      height: height * 1.12,
      child: Opacity(
        opacity: fade,
        child: Stack(clipBehavior: Clip.none, children: <Widget>[
          // The shadow under the volume, on the wood.
          Positioned(
            left: -height * .02,
            right: -height * .02,
            top: height * .885,
            height: height * .13,
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  colors: <Color>[Color(0xE6000000), Color(0x8C000000), Color(0x00000000)],
                  stops: <double>[0, .45, 1],
                  transform: _Flat(),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            child: ColorFiltered(
              colorFilter: ColorFilter.mode(Color.fromRGBO(12, 8, 5, dark), BlendMode.srcATop),
              child: volume,
            ),
          ),
        ]),
      ),
    );
  }
}

/// Squeezes a round gradient into the oval of its box.
class _Flat extends GradientTransform {
  const _Flat();
  @override
  Matrix4 transform(Rect b, {TextDirection? textDirection}) => Matrix4.identity()
    ..translate(b.center.dx, b.center.dy)
    ..scale(b.width / b.shortestSide, b.height / b.shortestSide)
    ..translate(-b.center.dx, -b.center.dy);
}
