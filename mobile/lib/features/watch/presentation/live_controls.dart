import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/on_air.dart';
import '../application/watch_controllers.dart';

/// My microphone and my camera, for the host and for a guest on stage: always in front of me, each
/// button says what it does. Everything starts turned off for a guest: nothing is sent before a tap.
class LiveControls extends ConsumerWidget {
  const LiveControls({super.key, required this.recital, this.me, required this.onLeave});

  final Recital recital;

  /// My place on stage (null for the host).
  final Speaker? me;

  /// A guest leaves the stage.
  final VoidCallback? onLeave;

  /// Starts sending with what was tapped on.
  Future<void> _start(WidgetRef ref, {required bool camera}) async {
    final ctrl = ref.read(recitalControllerProvider(recital.id).notifier);
    final guest = !recital.canHost;
    if (!guest) await ctrl.stop(); // the host does not listen to themselves
    await ref.read(onAirProvider.notifier).start(
          recital.id,
          camera: camera,
          muted: camera, // the camera button turns on the camera only
          asGuest: guest,
          address: () async => recital.simulated
              ? null
              : guest
                  ? (await ctrl.guestIngest()).webrtcUrl
                  : (await ctrl.ingest()).webrtcUrl,
          tell: ctrl.setMedia,
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final air = ref.watch(onAirProvider);
    final ctrl = ref.read(onAirProvider.notifier);
    final sending = air.sendingTo(recital.id);
    final mic = sending && !air.muted;
    final camera = sending && air.camera;
    final waiting = air.busy || (recital.simulated && !recital.canHost);
    final cameraAllowed = me?.showsCamera ?? true; // never for a child
    return Padding(
      key: const Key('live-controls'),
      padding: const EdgeInsets.fromLTRB(NafarSpacing.sm, NafarSpacing.xs, NafarSpacing.sm, NafarSpacing.sm),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        LiveControlButton(
          key: const Key('live-mute'),
          icon: mic ? Icons.mic : Icons.mic_off,
          label: mic ? l10n.liveMicOff : l10n.liveMicOn,
          on: mic,
          // A guest the host muted cannot turn the microphone back on.
          onTap: waiting || (me?.muted ?? false)
              ? null
              : () => unawaited(sending ? ctrl.setMuted(!air.muted) : _start(ref, camera: false)),
        ),
        if (cameraAllowed)
          LiveControlButton(
            key: const Key('live-camera'),
            icon: camera ? Icons.videocam : Icons.videocam_off,
            label: camera ? l10n.liveCameraOff : l10n.liveCameraOn,
            on: camera,
            onTap: waiting || air.cameraBusy
                ? null
                : () => unawaited(sending ? ctrl.setCamera(!air.camera) : _start(ref, camera: true)),
          ),
        if (camera)
          LiveControlButton(
            key: const Key('live-flip'),
            icon: Icons.cameraswitch,
            label: l10n.liveCameraFlip,
            on: true,
            onTap: air.cameraBusy ? null : () => unawaited(ctrl.flipCamera()),
          ),
        if (onLeave != null)
          LiveControlButton(
            key: const Key('live-guest-leave'),
            icon: Icons.logout,
            label: l10n.liveStepDown,
            on: false,
            onTap: onLeave,
          ),
      ]),
    );
  }
}

/// A round button with its action written under it. Lit: it is on.
class LiveControlButton extends StatelessWidget {
  const LiveControlButton({super.key, required this.icon, required this.label, required this.on, required this.onTap});

  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Semantics(
          button: true,
          enabled: onTap != null,
          label: label,
          excludeSemantics: true,
          onTap: onTap,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap ?? () {}, // a tap on a waiting button is not a tap on the picture
            child: Opacity(
              opacity: onTap == null ? 0.45 : 1,
              child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? NafarBrand.ivory : const Color(0x99081A24),
                    border: Border.all(color: on ? NafarBrand.ivory : const Color(0x80FAF8F1), width: 1.5),
                  ),
                  child: Icon(icon, size: 26, color: on ? NafarBrand.emerald : NafarBrand.ivory),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: const TextStyle(
                      color: NafarBrand.ivory,
                      fontSize: 12,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      shadows: <Shadow>[Shadow(blurRadius: 6)]),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// How many people are in the live right now, for everyone.
class LiveOnlineCount extends StatelessWidget {
  const LiveOnlineCount(this.count, {super.key = const Key('live-online')});

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
        label: context.l10n.livePeopleOnline(count),
        excludeSemantics: true,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: const Color(0x66081A24), borderRadius: BorderRadius.circular(18)),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            const Icon(Icons.people_alt_outlined, size: 18, color: NafarBrand.ivory),
            const SizedBox(width: 6),
            Text('$count', style: const TextStyle(color: NafarBrand.ivory, fontWeight: FontWeight.w800)),
          ]),
        ),
      );
}
