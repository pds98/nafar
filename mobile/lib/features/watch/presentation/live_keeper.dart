import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/watch.dart';
import '../application/guest_player.dart';
import '../application/on_air.dart';
import '../application/watch_controllers.dart';
import 'rtc_view.dart';

/// Keeps what this phone sends in step with the recital: the end of the live, leaving the stage,
/// or a microphone the host turned off stops or mutes the sender.
void syncOnAir(WidgetRef ref, String recitalId, RecitalViewState s) {
  final air = ref.read(onAirProvider);
  final r = s.recital;
  if (!air.sendingTo(recitalId)) return;
  final ctrl = ref.read(onAirProvider.notifier);
  if (s.removed) {
    unawaited(ctrl.stop()); // taken out of the live while on stage
    return;
  }
  if (r == null) return;
  if (!r.onAir) {
    unawaited(ctrl.stop());
    return;
  }
  if (air.asGuest) {
    final me = s.onStage.where((x) => x.isMe).firstOrNull;
    if (r.mySpeakStatus != SpeakStatus.onStage) {
      unawaited(ctrl.stop());
    } else if (me != null && me.muted && !air.muted) {
      unawaited(ctrl.setMuted(true));
    }
  }
}

/// Shows nothing: the sound of a live, wherever I am in the app.
///
/// The host hears the guests from the control room or any other screen, a guest keeps hearing the
/// host, and someone watching hears everyone. It is the only place live sound comes from (pictures
/// are silent on the web), so nobody is heard twice when two screens show the same person.
class LiveKeeper extends ConsumerStatefulWidget {
  const LiveKeeper({super.key, required this.recitalId});

  final String recitalId;

  @override
  ConsumerState<LiveKeeper> createState() => _LiveKeeperState();
}

class _LiveKeeperState extends ConsumerState<LiveKeeper> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // A guest away from the live screen: play the host again after a network cut.
    _tick = Timer.periodic(const Duration(seconds: 4), (_) {
      final air = ref.read(onAirProvider);
      final s = ref.read(recitalControllerProvider(widget.recitalId));
      if (!air.sendingTo(widget.recitalId) || !air.asGuest || !(s.recital?.onAir ?? false)) return;
      if (!s.playing && !s.starting) {
        unawaited(ref.read(recitalControllerProvider(widget.recitalId).notifier).play());
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.recitalId;
    final s = ref.watch(recitalControllerProvider(id));
    final air = ref.watch(onAirProvider);
    ref.listen<RecitalViewState>(recitalControllerProvider(id), (_, next) => syncOnAir(ref, id, next));
    final sending = air.sendingTo(id);
    final main = s.playing && s.webrtc && !(sending && !air.asGuest)
        ? ref.read(recitalControllerProvider(id).notifier).remote
        : null;
    final listening = (s.recital?.onAir ?? false) && (sending || s.playing);
    return Stack(children: <Widget>[
      if (main != null) RtcSound(main, key: const Key('live-sound-main')),
      if (listening)
        for (final sp in s.onStage)
          if (!sp.isMe) _GuestSound(recitalId: id, speakerId: sp.id, key: Key('live-sound-${sp.id}')),
    ]);
  }
}

class _GuestSound extends ConsumerWidget {
  const _GuestSound({super.key, required this.recitalId, required this.speakerId});

  final String recitalId;
  final String speakerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stream = ref.watch(guestPlayerProvider((recitalId: recitalId, speakerId: speakerId)));
    return stream == null ? const SizedBox.shrink() : RtcSound(stream);
  }
}
