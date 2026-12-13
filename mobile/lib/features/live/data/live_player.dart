import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

/// Plays one HLS audio rendition. Kept behind an interface so screens and
/// tests never depend on the platform audio plugin.
abstract class LivePlayer {
  Future<void> play(String url);
  Future<void> stop();
  Future<void> dispose();
}

class JustAudioLivePlayer implements LivePlayer {
  final AudioPlayer _player = AudioPlayer();

  @override
  Future<void> play(String url) async {
    await _player.setAudioSource(HlsAudioSource(Uri.parse(url)));
    // play() completes only when playback stops: do not wait for it.
    unawaited(_player.play());
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

final livePlayerProvider = Provider.autoDispose<LivePlayer>((ref) {
  final player = JustAudioLivePlayer();
  ref.onDispose(player.dispose);
  return player;
});
