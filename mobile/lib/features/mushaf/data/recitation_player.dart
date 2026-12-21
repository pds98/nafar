import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/offline/offline_files.dart';

import 'web_recitation_player_stub.dart' if (dart.library.js_interop) 'web_recitation_player.dart';

/// Plays a recitation: a list of files (one per verse, or one for the whole surah), gaplessly.
/// Behind an interface so screens and tests never touch the platform audio plugin.
abstract class RecitationPlayer {
  /// The track being played (index in the list given to [load]), null when stopped.
  Stream<int?> get index;
  Stream<bool> get playing;

  /// Playback failures (network lost, file missing...).
  Stream<Object> get errors;

  Future<void> load(List<String> urls, {int start = 0});
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
}

class JustAudioRecitationPlayer implements RecitationPlayer {
  JustAudioRecitationPlayer() {
    _sub = _player.playbackEventStream.listen((_) {}, onError: (Object e, StackTrace _) => _errors.add(e));
  }

  final AudioPlayer _player = AudioPlayer();
  final _errors = StreamController<Object>.broadcast();
  late final StreamSubscription<PlaybackEvent> _sub;

  @override
  Stream<int?> get index => _player.currentIndexStream;

  @override
  Stream<bool> get playing => _player.playingStream;

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Future<void> load(List<String> urls, {int start = 0}) async {
    await _player.setAudioSources(<AudioSource>[for (final u in urls) AudioSource.uri(Uri.parse(u))],
        initialIndex: start, preload: true);
  }

  @override
  Future<void> play() async {
    // play() completes only when playback stops: do not wait for it.
    unawaited(_player.play());
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() async {
    await _sub.cancel();
    await _errors.close();
    await _player.dispose();
  }
}

/// Plays the copy saved on this phone when there is one (no network needed), else the source.
class OfflineFirstPlayer implements RecitationPlayer {
  OfflineFirstPlayer(this._inner, this._files);

  final RecitationPlayer _inner;
  final OfflineFiles _files;

  @override
  Stream<int?> get index => _inner.index;
  @override
  Stream<bool> get playing => _inner.playing;
  @override
  Stream<Object> get errors => _inner.errors;

  @override
  Future<void> load(List<String> urls, {int start = 0}) =>
      _inner.load(<String>[for (final u in urls) _files.playable(u) ?? u], start: start);
  @override
  Future<void> play() => _inner.play();
  @override
  Future<void> pause() => _inner.pause();
  @override
  Future<void> stop() => _inner.stop();
  @override
  Future<void> dispose() => _inner.dispose();
}

/// The platform player, before the saved copies are taken into account. Overridden in tests.
final platformRecitationPlayerProvider = Provider.autoDispose<RecitationPlayer>((ref) {
  // In a browser, the audio element itself: Safari on iPhone plays a sound only when play() is
  // called while the tap is being handled, and just_audio waits for the network first.
  final player = webRecitationPlayer() ?? JustAudioRecitationPlayer();
  ref.onDispose(player.dispose);
  return player;
});

final recitationPlayerProvider = Provider.autoDispose<RecitationPlayer>(
    (ref) => OfflineFirstPlayer(ref.watch(platformRecitationPlayerProvider), ref.watch(offlineFilesProvider)));
