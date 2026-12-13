import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/models/live.dart';
import '../data/live_player.dart';
import '../data/live_repository.dart';

/// Audio-only qualities offered (kb/s). 48 is the default: it plays on 3G.
const liveQualities = <int>[48, 96, 160];

class LiveViewState {
  const LiveViewState({
    this.session,
    this.live,
    this.playing = false,
    this.starting = false,
    this.kbps = 48,
    this.lit = false,
    this.needsSignIn = false,
    this.error,
  });

  final LiveSession? session;
  final LiveState? live;
  final bool playing;
  final bool starting;
  final int kbps;
  final bool lit;

  /// The light needs an account (one light per person).
  final bool needsSignIn;
  final Object? error;

  bool get onAir => (live?.status ?? session?.status) == LiveStatus.live;
  bool get recitation => live?.recitationActive ?? false;

  LiveViewState copyWith({
    LiveSession? session,
    LiveState? live,
    bool? playing,
    bool? starting,
    int? kbps,
    bool? lit,
    bool? needsSignIn,
    Object? error,
    bool clearError = false,
  }) =>
      LiveViewState(
        session: session ?? this.session,
        live: live ?? this.live,
        playing: playing ?? this.playing,
        starting: starting ?? this.starting,
        kbps: kbps ?? this.kbps,
        lit: lit ?? this.lit,
        needsSignIn: needsSignIn ?? this.needsSignIn,
        error: clearError ? null : (error ?? this.error),
      );
}

/// One main-stage session: state polling, audio playback, heartbeats, light.
class LiveController extends StateNotifier<LiveViewState> {
  LiveController(this._id, this._repo, this._player)
      : super(const LiveViewState()) {
    unawaited(_init());
    _poll = Timer.periodic(pollEvery, (_) => refresh());
  }

  static const pollEvery = Duration(seconds: 5);
  static const heartbeatEvery = Duration(seconds: 30);

  final String _id;
  final LiveRepository _repo;
  final LivePlayer _player;
  Timer? _poll;
  Timer? _heartbeat;
  Playback? _playback;

  void _patch(LiveViewState Function(LiveViewState) f) {
    if (mounted) state = f(state);
  }

  Future<void> _init() async {
    try {
      final session = await _repo.session(_id);
      _patch((s) => s.copyWith(session: session));
      await refresh();
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
    try {
      final lit = await _repo.hasLit(_id);
      _patch((s) => s.copyWith(lit: lit));
    } on ApiException {
      // Signed out: the light button asks to sign in when tapped.
    }
  }

  Future<void> refresh() async {
    try {
      final live = await _repo.state(_id);
      final changed = live.status != state.live?.status;
      _patch((s) => s.copyWith(live: live, clearError: true));
      if (changed && state.session != null) {
        final session = await _repo.session(_id); // relay program, status
        _patch((s) => s.copyWith(session: session));
      }
      if (live.status == LiveStatus.ended && state.playing) await stop();
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
  }

  Future<void> play() async {
    if (state.playing || state.starting) return;
    _patch((s) => s.copyWith(starting: true, clearError: true));
    try {
      _playback = await _repo.playback(_id, renew: _playback?.token);
      await _player.play(_playback!.rendition(state.kbps).url);
      _patch((s) => s.copyWith(playing: true, starting: false));
      unawaited(_beat());
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(heartbeatEvery, (_) => _beat());
    } on Object catch (e) {
      _patch((s) => s.copyWith(starting: false, error: e));
    }
  }

  Future<void> _beat() async {
    final pb = _playback;
    if (pb == null || !state.playing) return;
    try {
      await _repo.heartbeat(_id, pb.token);
    } on ApiException catch (e) {
      if (e.statusCode == 401 && mounted) {
        // Token expired (after a long evening): renew, same listener.
        _playback = await _repo.playback(_id, renew: pb.token);
        await _player.play(_playback!.rendition(state.kbps).url);
      }
    }
  }

  Future<void> stop() async {
    _heartbeat?.cancel();
    await _player.stop();
    _patch((s) => s.copyWith(playing: false));
  }

  Future<void> setQuality(int kbps) async {
    _patch((s) => s.copyWith(kbps: kbps));
    final pb = _playback;
    if (state.playing && pb != null) {
      await _player.play(pb.rendition(kbps).url);
    }
  }

  /// Silent: no sound, no animation. One light per person and per event.
  Future<void> light() async {
    if (state.lit) return;
    try {
      final lit = await _repo.light(_id);
      _patch((s) => s.copyWith(lit: lit, needsSignIn: false));
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        _patch((s) => s.copyWith(needsSignIn: true));
      } else {
        _patch((s) => s.copyWith(error: e));
      }
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _heartbeat?.cancel();
    unawaited(_player.stop());
    super.dispose();
  }
}

final liveControllerProvider = StateNotifierProvider.autoDispose
    .family<LiveController, LiveViewState, String>(
  (ref, id) => LiveController(
    id,
    ref.watch(liveRepositoryProvider),
    ref.watch(livePlayerProvider),
  ),
);
