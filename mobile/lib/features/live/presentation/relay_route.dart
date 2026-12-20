import 'package:flutter/material.dart';

import '../../../core/models/live.dart';
import '../../../core/theme/tokens.dart';

/// NAFAR Relay as a route: one stop per city, the gold line fills up to the city on the mic and a
/// soft halo breathes around it. Shown outside recitation only; still when the phone asks for
/// less motion.
class RelayRoute extends StatefulWidget {
  const RelayRoute({super.key, required this.segments, required this.ink, required this.muted});

  final List<RelaySegment> segments;
  final Color ink;
  final Color muted;

  @override
  State<RelayRoute> createState() => _RelayRouteState();
}

class _RelayRouteState extends State<RelayRoute> with SingleTickerProviderStateMixin {
  late final AnimationController _halo =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = NafarMotion.of(context, _halo.duration!) == Duration.zero;
    if (still) {
      _halo.stop();
      _halo.value = 0;
    } else if (!_halo.isAnimating) {
      _halo.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _halo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final segs = <RelaySegment>[...widget.segments]..sort((a, b) => a.position.compareTo(b.position));
    final onAir = segs.indexWhere((s) => s.status == RelayStatus.onAir);
    final done = segs.lastIndexWhere((s) => s.status == RelayStatus.done);
    final reached = onAir >= 0 ? onAir : done;
    final progress = segs.length < 2 || reached < 0 ? 0.0 : reached / (segs.length - 1);
    const stop = 92.0;
    return SingleChildScrollView(
      key: const Key('relay-route'),
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: stop * segs.length,
        height: 96,
        child: Stack(children: <Widget>[
          Positioned(
            left: stop / 2,
            right: stop / 2,
            top: 21,
            child: Container(height: 3, color: widget.muted.withValues(alpha: 0.35)),
          ),
          Positioned(
            left: stop / 2,
            top: 21,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: progress),
              duration: NafarMotion.of(context, const Duration(milliseconds: 900)),
              curve: Curves.easeInOut,
              builder: (_, f, __) => Container(height: 3, width: stop * (segs.length - 1) * f, color: NafarBrand.gold),
            ),
          ),
          Row(children: <Widget>[
            for (var i = 0; i < segs.length; i++)
              SizedBox(
                width: stop,
                child: Column(key: Key('relay-stop-${segs[i].id}'), children: <Widget>[
                  SizedBox(
                    height: 45,
                    child: Center(child: _Dot(segs[i].status, halo: i == onAir ? _halo : null)),
                  ),
                  Text(segs[i].city,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: widget.ink,
                          fontWeight: i == onAir ? FontWeight.w800 : FontWeight.w600,
                          fontSize: 13)),
                  Text(segs[i].reciterName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: widget.muted, fontSize: 11.5)),
                ]),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.status, {this.halo});

  final RelayStatus status;
  final Animation<double>? halo;

  @override
  Widget build(BuildContext context) {
    final core = Container(
      width: status == RelayStatus.onAir ? 22 : 14,
      height: status == RelayStatus.onAir ? 22 : 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: status == RelayStatus.planned ? Colors.transparent : NafarBrand.gold,
        border: Border.all(color: NafarBrand.gold, width: 2),
      ),
      child: status == RelayStatus.onAir ? const Icon(Icons.mic, size: 13, color: NafarBrand.navy) : null,
    );
    final h = halo;
    if (h == null) return core;
    return AnimatedBuilder(
      animation: h,
      builder: (_, child) => Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: NafarBrand.gold.withValues(alpha: 0.10 + 0.18 * h.value),
        ),
        child: child,
      ),
      child: core,
    );
  }
}
