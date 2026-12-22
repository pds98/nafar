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
  int _session = 0; // changes at each start and stop: a late retry never revives an old live

  WhipPublisher get publisher => _pub;

  /// Opens the camera (unless [camera] is false: sound only), then sends to the address that
  /// [address] gives (null: simulation, preview only).
  Future<bool> start(String recitalId,
      {required bool camera, required Future<String?> Function() address, bool asGuest = false}) async {
    if (state.busy) return false;
    if (state.sending) await stop();
    final session = ++_session;
    state = OnAirState(recitalId: recitalId, busy: true, camera: camera, asGuest: asGuest);
    try {
      await _pub.open(camera: camera);
      _url = await address();
      await _pub.publish(_url);
      if (session != _session) return false; // stopped meanwhile
      if (mounted) state = OnAirState(recitalId: recitalId, sending: true, camera: camera, asGuest: asGuest);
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
    _sending(reconnecting: true);
    var error = cause;
    for (final wait in retryDelays) {
      await Future<void>.delayed(Duration(seconds: wait));
      if (gone()) return;
      try {
        await _pub.publish(_url);
        if (!gone()) _sending(reconnecting: false);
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

  void _sending({bool? muted, bool? reconnecting}) => state = OnAirState(
        recitalId: state.recitalId,
        sending: true,
        camera: state.camera,
        muted: muted ?? state.muted,
        asGuest: state.asGuest,
        reconnecting: reconnecting ?? state.reconnecting,
      );

  Future<void> setMuted(bool muted) async {
    if (!state.sending || state.muted == muted) return;
    await _pub.setMicMuted(muted);
    if (mounted) _sending(muted: muted);
  }

  Future<void> stop() async {
    final was = state;
    _session++;
    _url = null;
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
