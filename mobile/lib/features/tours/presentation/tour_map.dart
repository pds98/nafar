import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../../core/models/tours.dart';
import '../../../core/theme/tokens.dart';
import '../outline_data.dart';

/// Senegal, drawn from its outline (no map tiles, nothing fetched), with the tour's route traced in
/// gold from town to town. Tap a town to select it. Still when the phone asks for less motion.
class TourMap extends StatefulWidget {
  const TourMap({super.key, required this.stops, required this.selected, required this.onSelect});

  /// Stops inside the map (Senegal and The Gambia area).
  final List<TourStop> stops;
  final String? selected;
  final ValueChanged<TourStop> onSelect;

  /// The area drawn: Senegal and a margin.
  static const south = 12.15, north = 16.80, west = -17.65, east = -11.25;

  static bool inside(TourStop s) =>
      s.latitude >= south && s.latitude <= north && s.longitude >= west && s.longitude <= east;

  @override
  State<TourMap> createState() => _TourMapState();
}

class _TourMapState extends State<TourMap> with SingleTickerProviderStateMixin {
  late final AnimationController _trace = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (NafarMotion.of(context, _trace.duration!) == Duration.zero) {
      _trace.value = 1;
    } else if (_trace.value == 0) {
      _trace.forward();
    }
  }

  @override
  void dispose() {
    _trace.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final proj = _Projection(Size(box.maxWidth, box.maxWidth * _Projection.aspect));
        return GestureDetector(
          key: const Key('tour-map'),
          onTapUp: (d) {
            TourStop? best;
            var bestD = 28.0;
            for (final s in widget.stops) {
              final dist = (proj.of(s.latitude, s.longitude) - d.localPosition).distance;
              if (dist < bestD) {
                best = s;
                bestD = dist;
              }
            }
            if (best != null) widget.onSelect(best);
          },
          child: AnimatedBuilder(
            animation: _trace,
            builder: (_, __) => CustomPaint(
              size: proj.size,
              painter: _MapPainter(proj, widget.stops, widget.selected, Curves.easeInOut.transform(_trace.value),
                  Directionality.of(context)),
            ),
          ),
        );
      });
}

class _Projection {
  _Projection(this.size);

  final Size size;
  static final double _k = math.cos((TourMap.south + TourMap.north) / 2 * math.pi / 180);
  static double get aspect => (TourMap.north - TourMap.south) / ((TourMap.east - TourMap.west) * _k);

  Offset of(double lat, double lng) => Offset(
        (lng - TourMap.west) / (TourMap.east - TourMap.west) * size.width,
        (TourMap.north - lat) / (TourMap.north - TourMap.south) * size.height,
      );

  Path outline(List<(double, double)> pts) {
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final o = of(pts[i].$1, pts[i].$2);
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    return path..close();
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.proj, this.stops, this.selected, this.t, this.dir);

  final _Projection proj;
  final List<TourStop> stops;
  final String? selected;
  final double t;
  final TextDirection dir;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(proj.outline(gambiaOutline), Paint()..color = NafarColors.sand100);
    final land = proj.outline(senegalOutline);
    canvas.drawPath(land, Paint()..color = const Color(0xFFE6EFE9));
    canvas.drawPath(
        land,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = NafarColors.primary.withValues(alpha: 0.45));

    // the route, traced up to t
    if (stops.length > 1) {
      final route = Path();
      for (var i = 0; i < stops.length; i++) {
        final o = proj.of(stops[i].latitude, stops[i].longitude);
        i == 0 ? route.moveTo(o.dx, o.dy) : route.lineTo(o.dx, o.dy);
      }
      final metrics = route.computeMetrics().toList();
      final total = metrics.fold<double>(0, (n, m) => n + m.length);
      var left = total * t;
      final traced = Path();
      for (final PathMetric m in metrics) {
        if (left <= 0) break;
        traced.addPath(m.extractPath(0, math.min(left, m.length)), Offset.zero);
        left -= m.length;
      }
      canvas.drawPath(
          route,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = NafarBrand.gold.withValues(alpha: 0.25));
      canvas.drawPath(
          traced,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = NafarBrand.gold);
    }

    // the towns, appearing as the line reaches them
    for (var i = 0; i < stops.length; i++) {
      final s = stops[i];
      final reached = stops.length < 2 || t >= i / (stops.length - 1) - 0.001;
      final o = proj.of(s.latitude, s.longitude);
      final sel = s.id == selected;
      if (sel) canvas.drawCircle(o, 16, Paint()..color = NafarBrand.gold.withValues(alpha: 0.25));
      canvas.drawCircle(o, sel ? 9 : 7, Paint()..color = reached && s.done ? NafarBrand.gold : NafarBrand.ivory);
      canvas.drawCircle(
          o,
          sel ? 9 : 7,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = reached ? NafarColors.primary : NafarColors.textMuted);
      final label = TextPainter(
        text: TextSpan(
            text: s.city,
            style: TextStyle(
                color: NafarColors.primary,
                fontSize: sel ? 13 : 12,
                fontWeight: sel ? FontWeight.w800 : FontWeight.w600,
                fontFamily: NafarTypography.fontFamily)),
        textDirection: dir,
      )..layout();
      final right = o.dx + 12 + label.width < size.width;
      label.paint(canvas, Offset(right ? o.dx + 12 : o.dx - 12 - label.width, o.dy - label.height / 2));
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.t != t || old.selected != selected || old.stops != stops;
}
