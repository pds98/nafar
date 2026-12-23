import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'clip_player.dart';

ClipPlayer? webClipPlayer() => WebClipPlayer();

/// One browser audio element for all clips: once a tap has started it, Safari on iPhone lets the next
/// clips follow. A clip's end is watched every 30 ms (the browser's own event is four times slower).
class WebClipPlayer implements ClipPlayer {
  WebClipPlayer() {
    _audio
      ..preload = 'auto'
      ..addEventListener('loadedmetadata', ((web.Event _) => _seek()).toJS)
      ..addEventListener('ended', ((web.Event _) => _next()).toJS)
      ..addEventListener('error', ((web.Event _) {
        if (_clips.isNotEmpty) _errors.add(StateError('audio error ${_audio.error?.code}'));
      }).toJS);
  }

  final web.HTMLAudioElement _audio = web.HTMLAudioElement();
  final _index = StreamController<int>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _finished = StreamController<void>.broadcast();
  final _errors = StreamController<Object>.broadcast();
  List<AudioClip> _clips = const <AudioClip>[];
  int _i = 0;
  double _speed = 1;
  String? _src;
  Timer? _watch;

  @override
  Stream<int> get index => _index.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<void> get finished => _finished.stream;
  @override
  Stream<Object> get errors => _errors.stream;

  void _seek() {
    if (_i < _clips.length) _audio.currentTime = _clips[_i].start ?? 0;
  }

  void _start(int i) {
    _i = i;
    final c = _clips[i];
    if (_src != c.url) {
      _src = c.url;
      _audio.src = c.url; // the start is set as soon as the length is known
    } else {
      _seek();
    }
    _audio
      ..defaultPlaybackRate = _speed
      ..playbackRate = _speed;
    _index.add(i);
    _go();
  }

  void _go() {
    _audio.play().toDart.then((_) {}, onError: (Object e) {
      if (_clips.isEmpty) return;
      // changing the source while it loads interrupts the previous play(): not a failure
      if ('$e'.contains('AbortError')) return;
      _halt();
      _errors.add(e);
    });
    _playing.add(true);
    _watch ??= Timer.periodic(const Duration(milliseconds: 30), (_) {
      if (_i >= _clips.length || _audio.paused || _audio.seeking) return;
      final end = _clips[_i].end;
      if (end != null && _audio.readyState > 0 && _audio.currentTime >= end) _next();
    });
  }

  void _next() {
    if (_clips.isEmpty) return;
    if (_i + 1 < _clips.length) {
      _start(_i + 1);
      return;
    }
    _halt();
    _clips = const <AudioClip>[];
    _finished.add(null);
  }

  void _halt() {
    _watch?.cancel();
    _watch = null;
    _audio.pause();
    _playing.add(false);
  }

  @override
  void play(List<AudioClip> clips, {double speed = 1}) {
    _clips = List<AudioClip>.of(clips);
    _speed = speed;
    if (_clips.isNotEmpty) _start(0);
  }

  @override
  void pause() => _halt();

  @override
  void resume() {
    if (_clips.isNotEmpty) _go();
  }

  @override
  void stop() {
    _clips = const <AudioClip>[];
    _halt();
  }

  @override
  Future<void> dispose() async {
    stop();
    _audio.removeAttribute('src');
    await _index.close();
    await _playing.close();
    await _finished.close();
    await _errors.close();
  }
}
