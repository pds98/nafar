import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/offline/offline_files.dart';
import 'web_clip_player_stub.dart' if (dart.library.js_interop) 'web_clip_player.dart';

/// A recording, or a part of it (seconds).
class AudioClip {
  const AudioClip(this.url, {this.start, this.end});

  final String url;
  final double? start;
  final double? end;

  @override
  bool operator ==(Object other) => other is AudioClip && other.url == url && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(url, start, end);

  @override
  String toString() => '$url[$start-$end]';
}

/// Plays a list of clips one after the other, to repeat a verse or a few words.
abstract class ClipPlayer {
  /// The clip being played (index in the list), as it starts.
  Stream<int> get index;
  Stream<bool> get playing;

  /// The whole list was played.
  Stream<void> get finished;
  Stream<Object> get errors;

  /// Starts at once: on iPhone's browser the sound must begin while the tap is being handled.
  void play(List<AudioClip> clips, {double speed = 1});
  void pause();
  void resume();
  void stop();
  Future<void> dispose();
}

class JustAudioClipPlayer implements ClipPlayer {
  JustAudioClipPlayer() {
    _subs = <StreamSubscription<Object?>>[
      _player.playbackEventStream.listen((_) {}, onError: (Object e, StackTrace _) => _errors.add(e)),
      _player.currentIndexStream.listen((i) {
        if (i != null && _loaded) _index.add(i);
      }),
      _player.playerStateStream.listen((s) {
        final done = s.processingState == ProcessingState.completed;
        _playing.add(s.playing && !done);
        if (done && _loaded) {
          _loaded = false;
          _finished.add(null);
        }
      }),
    ];
  }

  final AudioPlayer _player = AudioPlayer();
  final _index = StreamController<int>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _finished = StreamController<void>.broadcast();
  final _errors = StreamController<Object>.broadcast();
  late final List<StreamSubscription<Object?>> _subs;
  bool _loaded = false;

  static Duration? _d(double? s) => s == null ? null : Duration(milliseconds: (s * 1000).round());

  @override
  Stream<int> get index => _index.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<void> get finished => _finished.stream;
  @override
  Stream<Object> get errors => _errors.stream;

  @override
  void play(List<AudioClip> clips, {double speed = 1}) => unawaited(_play(clips, speed));

  Future<void> _play(List<AudioClip> clips, double speed) async {
    try {
      _loaded = false;
      await _player.setAudioSources(<AudioSource>[
        for (final c in clips)
          c.start == null && c.end == null
              ? AudioSource.uri(Uri.parse(c.url))
              : ClippingAudioSource(child: AudioSource.uri(Uri.parse(c.url)), start: _d(c.start), end: _d(c.end)),
      ], initialIndex: 0, preload: true);
      await _player.setSpeed(speed);
      _loaded = true;
      _index.add(0);
      unawaited(_player.play());
    } on Object catch (e) {
      _errors.add(e);
    }
  }

  @override
  void pause() => unawaited(_player.pause());
  @override
  void resume() => unawaited(_player.play());
  @override
  void stop() {
    _loaded = false;
    unawaited(_player.stop());
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _player.dispose();
    await _index.close();
    await _playing.close();
    await _finished.close();
    await _errors.close();
  }
}

/// Plays the copy saved on this phone when there is one, else the source.
class OfflineFirstClipPlayer implements ClipPlayer {
  OfflineFirstClipPlayer(this._inner, this._files);

  final ClipPlayer _inner;
  final OfflineFiles _files;

  @override
  Stream<int> get index => _inner.index;
  @override
  Stream<bool> get playing => _inner.playing;
  @override
  Stream<void> get finished => _inner.finished;
  @override
  Stream<Object> get errors => _inner.errors;
  @override
  void play(List<AudioClip> clips, {double speed = 1}) => _inner.play(
      <AudioClip>[for (final c in clips) AudioClip(_files.playable(c.url) ?? c.url, start: c.start, end: c.end)],
      speed: speed);
  @override
  void pause() => _inner.pause();
  @override
  void resume() => _inner.resume();
  @override
  void stop() => _inner.stop();
  @override
  Future<void> dispose() => _inner.dispose();
}

final clipPlayerProvider = Provider.autoDispose<ClipPlayer>((ref) {
  final player = OfflineFirstClipPlayer(webClipPlayer() ?? JustAudioClipPlayer(), ref.watch(offlineFilesProvider));
  ref.onDispose(player.dispose);
  return player;
});
