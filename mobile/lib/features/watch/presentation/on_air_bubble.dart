import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/tokens.dart';
import '../application/on_air.dart';
import 'live_keeper.dart';
import 'live_stage_screen.dart';
import 'rtc_view.dart';

/// A small floating picture of my own camera while I am live (host or guest) and the live is
/// not on screen: it shows I am still on air, anywhere in the app. Drag it to move it; tap it to
/// go back to the live.
class OnAirBubble extends ConsumerStatefulWidget {
  const OnAirBubble({super.key, required this.navigatorKey});

  /// The app's top navigator, to open the live over every screen.
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  ConsumerState<OnAirBubble> createState() => _OnAirBubbleState();
}

class _OnAirBubbleState extends ConsumerState<OnAirBubble> with SingleTickerProviderStateMixin {
  static const _w = 96.0, _h = 140.0;
  Offset? _pos; // top-left, in the screen
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _open(String id) => widget.navigatorKey.currentState?.push(LiveStageScreen.route(id));

  @override
  Widget build(BuildContext context) {
    final air = ref.watch(onAirProvider);
    final open = ref.watch(stageOpenProvider);
    final id = air.recitalId;
    final show = air.sending && id != null && open != id;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (show && !reduce && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if ((!show || reduce) && _pulse.isAnimating) {
      _pulse.stop();
    }
    if (!show) return const SizedBox.shrink();
    final media = MediaQuery.of(context);
    final size = media.size;
    final pad = media.padding;
    final minX = 8.0, maxX = size.width - _w - 8;
    final minY = pad.top + 8, maxY = size.height - _h - pad.bottom - 88; // above the bottom bar
    final pos = _pos ?? Offset(maxX, maxY);
    final clamped =
        Offset(pos.dx.clamp(minX, maxX < minX ? minX : maxX), pos.dy.clamp(minY, maxY < minY ? minY : maxY));
    final preview = ref.read(onAirProvider.notifier).publisher.preview;
    final l10n = context.l10n;
    return Positioned(
      left: clamped.dx,
      top: clamped.dy,
      // Above the app's pages: give it its own Material so texts use the app's font.
      child: Material(
        type: MaterialType.transparency,
        child: Semantics(
          button: true,
          label: l10n.liveBackToLive,
          child: GestureDetector(
            key: const Key('on-air-bubble'),
            onTap: () => _open(id),
            onPanUpdate: (d) => setState(() => _pos = clamped + d.delta),
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (_, child) => Container(
                width: _w,
                height: _h,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: NafarStatusColors.live, width: 2.5),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                        color: NafarStatusColors.live.withValues(alpha: 0.25 + 0.35 * _pulse.value), blurRadius: 18),
                    const BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 4)),
                  ],
                ),
                child: child,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15.5),
                child: Stack(children: <Widget>[
                  Positioned.fill(
                    child: preview != null && air.camera
                        ? RtcStreamView(preview, mirror: air.front)
                        : const DecoratedBox(
                            decoration: BoxDecoration(gradient: recitalGradientBubble),
                            child: Center(child: Icon(Icons.graphic_eq, color: NafarBrand.gold, size: 36)),
                          ),
                  ),
                  Positioned(
                    left: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: NafarStatusColors.live, borderRadius: BorderRadius.circular(6)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                        const Icon(Icons.circle, size: 7, color: Colors.white),
                        const SizedBox(width: 3),
                        Text(l10n.liveOnAirShort,
                            style: const TextStyle(
                                fontFamily: 'Manrope',
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900)),
                      ]),
                    ),
                  ),
                  if (air.muted)
                    const Positioned(
                        right: 6, top: 6, child: Icon(Icons.mic_off, size: 16, color: NafarBrand.goldLight)),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      color: const Color(0x99000000),
                      child: const Icon(Icons.open_in_full, size: 16, color: NafarBrand.ivory),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const recitalGradientBubble = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: <Color>[NafarBrand.emerald, NafarBrand.navy],
);

/// Puts [OnAirBubble] over every screen of the app, and keeps the live heard on all of them.
class OnAirLayer extends ConsumerWidget {
  const OnAirLayer({super.key, required this.navigatorKey, required this.child});

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final air = ref.watch(onAirProvider);
    final live = air.sending ? air.recitalId : ref.watch(stageOpenProvider) ?? ref.watch(recitalOpenProvider);
    return Stack(children: <Widget>[
      Positioned.fill(child: child),
      if (live != null) LiveKeeper(key: ValueKey<String>('live-keeper-$live'), recitalId: live),
      OnAirBubble(navigatorKey: navigatorKey),
    ]);
  }
}
