import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;

import '../../../core/models/watch.dart';
import '../../../core/theme/tokens.dart';
import '../application/guest_player.dart';
import 'rtc_view.dart';
import 'watch_widgets.dart';

/// A small picture of someone on stage. A child, or someone sound only: their name, never a picture.
class StageTile extends StatelessWidget {
  const StageTile({
    super.key,
    required this.name,
    required this.stream,
    required this.muted,
    required this.soundOnly,
    this.mirror = false,
  });

  final String name;
  final MediaStream? stream;
  final bool muted;
  final bool soundOnly;
  final bool mirror;

  @override
  Widget build(BuildContext context) {
    final stream = this.stream;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 104,
        height: 144,
        child: Stack(children: <Widget>[
          Positioned.fill(
            child: stream != null && !soundOnly
                ? RtcStreamView(stream, mirror: mirror)
                : ColoredBox(
                    color: NafarColors.stageSurface,
                    child: Center(child: InitialsAvatar(name, size: 52)),
                  ),
          ),
          Positioned(
            left: 6,
            right: 6,
            bottom: 6,
            child: Row(children: <Widget>[
              if (muted) const Icon(Icons.mic_off, size: 14, color: NafarBrand.goldLight),
              if (soundOnly) const Icon(Icons.videocam_off, size: 14, color: NafarBrand.goldLight),
              const SizedBox(width: 2),
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: NafarBrand.ivory,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        shadows: <Shadow>[Shadow(blurRadius: 4)])),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// A guest on stage as everyone inside sees them. Their sound comes from LiveKeeper.
class GuestTile extends ConsumerWidget {
  const GuestTile(this.speaker, {super.key, required this.recitalId});

  final String recitalId;
  final Speaker speaker;

  @override
  Widget build(BuildContext context, WidgetRef ref) => StageTile(
        name: speaker.displayName,
        stream: ref.watch(guestPlayerProvider((recitalId: recitalId, speakerId: speaker.id))),
        muted: speaker.muted || !speaker.micOn,
        soundOnly: !speaker.showsCamera || !speaker.cameraOn,
      );
}
