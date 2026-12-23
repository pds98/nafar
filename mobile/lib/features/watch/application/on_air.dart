import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/webrtc_live.dart';

/// What this phone sends to a recital: the host's camera, or a guest's on stage.
class OnAirState {
  const OnAirState({
    this.recitalId,
    this.sending = false,
    this.busy = false,
    this.camera = true,
    this.muted = false,
    this.asGuest = false,
    this.reconnecting = false,
    this.front = true,
    this.cameraBusy = false,
    this.error,
  });

  final String? recitalId;
  final bool sending;
  final bool busy;
  final bool camera;
  final bool muted;
  final bool asGuest;

  /// The network dropped: sending again as soon as it is back.
  final bool reconnecting;
  final Object? error;

  /// The front camera (seen like in a mirror) or the back one.
  final bool front;

  /// The camera is opening or turning.
  final bool cameraBusy;

  OnAirState copyWith(
          {bool? sending,
          bool? camera,
          bool? muted,
          bool? reconnecting,
          bool? front,
          bool? cameraBusy,
          Object? error,
          bool clearError = false}) =>
      OnAirState(
        recitalId: recitalId,
        sending: sending ?? this.sending,
        busy: busy,
        camera: camera ?? this.camera,
        muted: muted ?? this.muted,
        asGuest: asGuest,
        reconnecting: reconnecting ?? this.reconnecting,
        front: front ?? this.front,
        cameraBusy: cameraBusy ?? this.cameraBusy,
        error: clearError ? null : (error ?? this.error),
      );

  bool sendingTo(String id) => sending && recitalId == id;
}

/// Lives as long as the app: the live goes on while the host or the guest moves between screens.
class OnAirController extends StateNotifier<OnAirState> {
  OnAirController(this._pub) : super(const OnAirState()) {
    _errors = _pub.errors.listen((e) => unawaited(_reconnect(e)));
  }

  /// Waits before each new try after a cut: about a minute and a half in all.
  static const retryDelays = <int>[1, 2, 3, 5, 5, 8, 8, 10, 10, 15, 15];

  final WhipPublisher _pub;
  late final StreamSubscription<Object> _errors;
  String? _url;
  Future<void> Function(bool mic, bool camera)? _tell;
  int _session = 0; // changes at each start and stop: a late retry never revives an old live

  WhipPublisher get publisher => _pub;

  /// Opens the camera (unless [camera] is false: sound only), then sends to the address that
  /// [address] gives (null: simulation, preview only). [muted]: the microphone waits, turned off.
  /// [tell] says to the others what is on, at the start and after each change.
  Future<bool> start(String recitalId,
      {required bool camera,
      required Future<String?> Function() address,
      bool asGuest = false,
      bool muted = false,
      Future<void> Function(bool mic, bool camera)? tell}) async {
    if (state.busy) return false;
    if (state.sending) await stop();
    final session = ++_session;
    state = OnAirState(recitalId: recitalId, busy: true, camera: camera, asGuest: asGuest, muted: muted);
    try {
      await _pub.open(camera: camera);
      if (muted) await _pub.setMicMuted(true);
      _url = await address();
      await _pub.publish(_url);
      if (session != _session) return false; // stopped meanwhile
      if (mounted) {
        state = OnAirState(recitalId: recitalId, sending: true, camera: camera, asGuest: asGuest, muted: muted);
      }
      _tell = tell;
      _told();
      return true;
    } on Object catch (e) {
      if (session != _session) return false;
      await _pub.stop();
      if (mounted) state = OnAirState(recitalId: recitalId, camera: camera, asGuest: asGuest, error: e);
      return false;
    }
  }

  /// The connection to the live server was lost (phone changing network, tunnel...): the camera
  /// stays open and the live is sent again to the same address.
  Future<void> _reconnect(Object cause) async {
    if (!mounted || !state.sending || state.reconnecting) return;
    final session = _session;
    bool gone() => !mounted || session != _session;
    state = state.copyWith(reconnecting: true);
    var error = cause;
    for (final wait in retryDelays) {
      await Future<void>.delayed(Duration(seconds: wait));
      if (gone()) return;
      try {
        await _pub.publish(_url);
        if (!gone()) state = state.copyWith(reconnecting: false);
        return;
      } on Object catch (e) {
        error = e;
        if (gone()) return;
      }
    }
    final was = state;
    await stop();
    if (mounted) {
      state = OnAirState(recitalId: was.recitalId, camera: was.camera, asGuest: was.asGuest, error: error);
    }
  }

  /// Best effort: only an icon or a name instead of the picture depends on it.
  void _told() {
    final tell = _tell;
    if (tell != null && state.sending) {
      unawaited(tell(!state.muted, state.camera).then((_) {}, onError: (Object _) {}));
    }
  }

  /// Turns my camera on or off; the sound goes on.
  Future<void> setCamera(bool on) => on == state.camera ? Future<void>.value() : _camera(on: on, front: state.front);

  /// Front camera, back camera.
  Future<void> flipCamera() => state.camera ? _camera(on: true, front: !state.front) : Future<void>.value();

  Future<void> _camera({required bool on, required bool front}) async {
    if (!state.sending || state.cameraBusy) return;
    final session = _session;
    bool gone() => !mounted || session != _session;
    final was = state;
    state = state.copyWith(cameraBusy: true, clearError: true);
    var again = false;
    try {
      again = await _pub.setCamera(on: on, front: front);
      if (gone()) return;
      state = state.copyWith(camera: on, front: front, cameraBusy: false);
    } on Object catch (e) {
      if (gone()) return;
      // Refused, or this phone has no such camera: back to the one that worked, if any.
      var back = false;
      if (was.camera) {
        try {
          again = await _pub.setCamera(on: true, front: was.front);
          back = true;
        } on Object {
          // no camera any more: the sound goes on
        }
        if (gone()) return;
      }
      state = state.copyWith(camera: back, front: was.front, cameraBusy: false, error: e);
    }
    _told();
    if (!again) return;
    try {
      await _pub.publish(_url);
    } on Object catch (e) {
      if (!gone()) await _reconnect(e);
    }
  }

  Future<void> setMuted(bool muted) async {
    if (!state.sending || state.muted == muted) return;
    await _pub.setMicMuted(muted);
    if (mounted) state = state.copyWith(muted: muted);
    _told();
  }

  Future<void> stop() async {
    final was = state;
    _session++;
    _url = null;
    _tell = null;
    await _pub.stop();
    if (mounted) state = OnAirState(recitalId: was.recitalId, camera: was.camera, asGuest: was.asGuest);
  }

  @override
  void dispose() {
    unawaited(_errors.cancel());
    super.dispose();
  }
}

final onAirProvider = StateNotifierProvider<OnAirController, OnAirState>(
    (ref) => OnAirController(ref.watch(whipPublisherProvider)));

/// The recital whose full-screen live is open on this phone (null: none). While the host or a
/// guest sends and the live is not on screen, a small floating picture shows they are still on air.
final stageOpenProvider = StateProvider<String?>((ref) => null);

/// The recital page open on this phone (null: none): its sound goes on under the page.
final recitalOpenProvider = StateProvider<String?>((ref) => null);
