import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../circles/circles_api.dart' show initials;

/// Someone in the rows. [name] null: the place kept for whoever is reading the invitation.
typedef Place = ({String? name, bool women, bool me});

/// The courtyard with its prayer rugs laid on the floor, in the perspective of the picture: one rug
/// per person, men's rows then women's rows, the imam alone in front.
class PrayerRows extends StatelessWidget {
  const PrayerRows({super.key, required this.places, this.imam, this.onImam});

  /// In the order they joined, without the imam.
  final List<Place> places;
  final Place? imam;
  final VoidCallback? onImam;

  static const _perRow = 5, _maxRows = 3;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        // The picture (9:16) covers the box from the top; these come from its vanishing point.
        final pic = math.max(w, h * 9 / 16);
        // Lifted so that the floor fills most of the view.
        final lift = math.max(0.0, math.min(pic * 16 / 9 - h, pic * 16 / 9 * .532 - h * .26));
        final cx = w / 2, horizon = pic * 16 / 9 * .532 - lift;
        final men = places.where((p) => !p.women).toList(), women = places.where((p) => p.women).toList();
        final rows = <List<Place>>[
          for (final g in <List<Place>>[men, women])
            for (var i = 0; i < g.length; i += _perRow) g.sublist(i, math.min(g.length, i + _perRow)),
        ];
        final shown = rows.length <= _maxRows
            ? rows
            : <List<Place>>[
                // Always a women's row in sight when there is one.
                ...rows.take(_maxRows - 1),
                women.isEmpty ? rows[_maxRows - 1] : rows[math.max(_maxRows - 1, (men.length / _perRow).ceil())],
              ];
        const step = 1.5;
        final cam = _Floor(cx, horizon, pic * 1.17, 2.6);
        // The nearest row lies whole above the lower edge, and its five rugs fit in the width.
        final near = math.max(cam.focal * cam.height / (h * .88 - horizon), cam.focal * 3.9 / w);
        final front = near + step * (math.max(shown.length, 1) - 1);
        return ClipRect(
          child: Stack(fit: StackFit.expand, children: <Widget>[
            Positioned(
              left: (w - pic) / 2,
              top: -lift,
              width: pic,
              height: pic * 16 / 9,
              child: Image.asset('assets/images/courtyard.webp', fit: BoxFit.fill),
            ),
            _rug(cam, 0, front + 1.75, imam ?? (name: null, women: false, me: false), leader: true),
            for (var r = 0; r < shown.length; r++)
              for (var i = 0; i < shown[r].length; i++)
                _rug(cam, _seat(i, shown[r].length), front - step * r, shown[r][i]),
          ]),
        );
      });

  /// A row fills from the middle: shoulder to shoulder behind the imam.
  static double _seat(int i, int n) => (i - (n - 1) / 2) * .76;

  Widget _rug(_Floor cam, double x, double z, Place p, {bool leader = false}) {
    const w = .70, d = 1.24;
    final empty = p.name == null;
    final at = cam.at(x, z + d * .30), size = cam.scale(z + d * .30) * .40;
    return Positioned.fill(
      child: Stack(clipBehavior: Clip.none, children: <Widget>[
        Positioned(
          left: 0,
          top: 0,
          child: Transform(
            transform: cam.lay(x - w / 2 + .03, z - .05, w, d),
            child: const DecoratedBox(
              decoration: BoxDecoration(boxShadow: <BoxShadow>[BoxShadow(color: Color(0x80201A14), blurRadius: 14)]),
              child: SizedBox(width: _Floor.px, height: _Floor.px * d / w),
            ),
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          child: Transform(
            transform: cam.lay(x - w / 2, z, w, d),
            child: Opacity(
              opacity: empty ? .82 : 1,
              child: Image.asset(
                p.women ? 'assets/images/rug_women.webp' : 'assets/images/rug_men.webp',
                width: _Floor.px,
                height: _Floor.px * d / w,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ),
        Positioned(
          left: at.dx - size / 2,
          top: at.dy - size * .62,
          width: size,
          height: size,
          child: GestureDetector(
            key: leader ? const Key('prayer-imam') : null,
            onTap: leader ? onImam : null,
            child: Semantics(
              label: p.name,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.me ? const Color(0xFFE2C68B) : empty ? const Color(0xB3FFFFFF) : const Color(0xFFFAF8F1),
                  border: Border.all(color: const Color(0xFFC9A45C), width: leader || p.me ? 2.5 : 1),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(color: Color(0x66000000), blurRadius: 5, offset: Offset(0, 3)),
                  ],
                ),
                child: empty
                    ? Icon(leader ? Icons.mosque_outlined : Icons.add, size: size * .55, color: const Color(0xFF073B32))
                    : ExcludeSemantics(
                        child: Text(initials(p.name!),
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                                fontSize: size * .40, fontWeight: FontWeight.w800, color: const Color(0xFF073B32))),
                      ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// A flat floor seen by a camera [height] metres up, looking straight ahead.
class _Floor {
  const _Floor(this.cx, this.horizon, this.focal, this.height);
  final double cx, horizon, focal, height;

  static const px = 160.0;

  double scale(double z) => focal / z;
  Offset at(double x, double z) => Offset(cx + focal * x / z, horizon + focal * height / z);

  /// Lays a child [px] wide on the floor: its left edge at [x], its near edge at [z], [w] by [d] metres.
  Matrix4 lay(double x, double z, double w, double d) {
    // Child point (u, v) in pixels: X = x + u*w/px, Z = z + d - v*w/px (its top is the far end).
    final m = w / px, far = z + d;
    return Matrix4(
      focal * m, 0, 0, 0, //
      -m * cx, -m * horizon, 0, -m, //
      0, 0, 1, 0, //
      focal * x + cx * far, focal * height + horizon * far, 0, far,
    );
  }
}
