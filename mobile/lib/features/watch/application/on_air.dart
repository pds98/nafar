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
    this.error,
  });

  final String? recitalId;
  final bool sending;
  final bool busy;
  final bool camera;
  final bool muted;
  final bool asGuest;
  final Object? error;

  bool sendingTo(String id) => sending && recitalId == id;
}

/// Lives as long as the app: the live goes on while the host or the guest moves between screens.
class OnAirController extends StateNotifier<OnAirState> {
  OnAirController(this._pub) : super(const OnAirState());

  final WhipPublisher _pub;

  WhipPublisher get publisher => _pub;

  /// Opens the camera (unless [camera] is false: sound only), then sends to the address that
  /// [address] gives (null: simulation, preview only).
  Future<bool> start(String recitalId,
      {required bool camera, required Future<String?> Function() address, bool asGuest = false}) async {
    if (state.busy) return false;
    if (state.sending) await stop();
    state = OnAirState(recitalId: recitalId, busy: true, camera: camera, asGuest: asGuest);
    try {
      await _pub.open(camera: camera);
      await _pub.publish(await address());
      if (mounted) state = OnAirState(recitalId: recitalId, sending: true, camera: camera, asGuest: asGuest);
      return true;
    } on Object catch (e) {
      await _pub.stop();
      if (mounted) state = OnAirState(recitalId: recitalId, camera: camera, asGuest: asGuest, error: e);
      return false;
    }
  }

  Future<void> setMuted(bool muted) async {
    if (!state.sending || state.muted == muted) return;
    await _pub.setMicMuted(muted);
    if (mounted) {
      state = OnAirState(
          recitalId: state.recitalId, sending: true, camera: state.camera, muted: muted, asGuest: state.asGuest);
    }
  }

  Future<void> stop() async {
    final was = state;
    await _pub.stop();
    if (mounted) state = OnAirState(recitalId: was.recitalId, camera: was.camera, asGuest: was.asGuest);
  }
}

final onAirProvider = StateNotifierProvider<OnAirController, OnAirState>(
    (ref) => OnAirController(ref.watch(whipPublisherProvider)));

/// The recital whose full-screen live is open on this phone (null: none). While the host or a
/// guest sends and the live is not on screen, a small floating picture shows they are still on air.
final stageOpenProvider = StateProvider<String?>((ref) => null);
