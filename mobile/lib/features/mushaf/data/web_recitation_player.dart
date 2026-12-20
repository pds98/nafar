import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'recitation_player.dart';

RecitationPlayer? webRecitationPlayer() => WebRecitationPlayer();

/// Plays a list of files with one browser audio element. Safari on iPhone lets a page make a
/// sound only from a tap: [load] sets the source and [play] calls the element's play() at once,
/// in the same turn as the tap, without waiting for the network. The element, once allowed, stays
/// allowed, so the next verses follow on their own.
class WebRecitationPlayer implements RecitationPlayer {
  WebRecitationPlayer() {
    _audio
      ..preload = 'auto'
      ..addEventListener('ended', ((web.Event _) => _advance()).toJS)
      ..addEventListener('playing', ((web.Event _) => _playing.add(true)).toJS)
      ..addEventListener('pause', ((web.Event _) => _playing.add(false)).toJS)
      ..addEventListener('error', ((web.Event _) {
        if (_urls.isNotEmpty) _errors.add(StateError('audio error ${_audio.error?.code}'));
      }).toJS);
  }

  final web.HTMLAudioElement _audio = web.HTMLAudioElement();
  final _index = StreamController<int?>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _errors = StreamController<Object>.broadcast();
  List<String> _urls = const <String>[];
  int _i = 0;

  @override
  Stream<int?> get index => _index.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Stream<Object> get errors => _errors.stream;

  void _start(int i) {
    _i = i;
    _audio.src = _urls[i];
    _index.add(i);
  }

  void _playNow() {
    _audio.play().toDart.then((_) {}, onError: (Object e) {
      _playing.add(false);
      _errors.add(e);
    });
  }

  void _advance() {
    if (_i + 1 < _urls.length) {
      _start(_i + 1);
      _playNow();
    } else {
      _playing.add(false);
    }
  }

  @override
  Future<void> load(List<String> urls, {int start = 0}) {
    _urls = List<String>.of(urls);
    if (_urls.isNotEmpty) _start(start);
    return Future<void>.value();
  }

  @override
  Future<void> play() {
    if (_urls.isNotEmpty) _playNow();
    return Future<void>.value();
  }

  @override
  Future<void> pause() {
    _audio.pause();
    return Future<void>.value();
  }

  @override
  Future<void> stop() {
    _audio.pause();
    _urls = const <String>[];
    _audio.removeAttribute('src');
    _audio.load();
    return Future<void>.value();
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _index.close();
    await _playing.close();
    await _errors.close();
  }
}
