import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

/// Plays one HLS audio rendition. Kept behind an interface so screens and
/// tests never depend on the platform audio plugin.
abstract class LivePlayer {
  /// Playback failures after `play` returned (network lost, token refused...).
  Stream<Object> get errors;

  Future<void> play(String url);
  Future<void> stop();
  Future<void> dispose();
}

class JustAudioLivePlayer implements LivePlayer {
  JustAudioLivePlayer() {
    _sub = _player.playbackEventStream.listen(
      (_) {},
      onError: (Object e, StackTrace _) => _errors.add(e),
    );
  }

  final AudioPlayer _player = AudioPlayer();
  final _errors = StreamController<Object>.broadcast();
  late final StreamSubscription<PlaybackEvent> _sub;

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Future<void> play(String url) async {
    await _player.setAudioSource(HlsAudioSource(Uri.parse(url)));
    // play() completes only when playback stops: do not wait for it.
    unawaited(_player.play());
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() async {
    await _sub.cancel();
    await _errors.close();
    await _player.dispose();
  }
}

final livePlayerProvider = Provider.autoDispose<LivePlayer>((ref) {
  final player = JustAudioLivePlayer();
  ref.onDispose(player.dispose);
  return player;
});
