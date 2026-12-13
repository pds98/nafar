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
    this.audioError = false,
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

  /// Playback stopped on its own (network lost...): the listener can tap play again.
  final bool audioError;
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
    bool? audioError,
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
        audioError: audioError ?? this.audioError,
        error: clearError ? null : (error ?? this.error),
      );
}

/// One main-stage session: state polling, audio playback, heartbeats, light.
class LiveController extends StateNotifier<LiveViewState> {
  LiveController(this._id, this._repo, this._player)
      : super(const LiveViewState()) {
    unawaited(_init());
    _poll = Timer.periodic(pollEvery, (_) => refresh());
    _errors = _player.errors.listen((_) => _onPlayerError());
  }

  static const pollEvery = Duration(seconds: 5);
  static const heartbeatEvery = Duration(seconds: 30);

  /// Renew the playback token this long before it expires.
  static const renewAhead = Duration(minutes: 5);

  final String _id;
  final LiveRepository _repo;
  final LivePlayer _player;
  Timer? _poll;
  Timer? _heartbeat;
  Timer? _renewal;
  StreamSubscription<Object>? _errors;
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
      if (!mounted) return;
      final changed = live.status != state.live?.status;
      _patch((s) => s.copyWith(live: live, clearError: true));
      if (changed && state.session != null) {
        final session = await _repo.session(_id); // relay program, status
        _patch((s) => s.copyWith(session: session));
      }
      if (mounted && live.status == LiveStatus.ended && state.playing) {
        await stop();
      }
    } on ApiException catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
  }

  Future<void> play() async {
    if (state.playing || state.starting) return;
    _patch(
        (s) => s.copyWith(starting: true, audioError: false, clearError: true));
    try {
      final pb = await _repo.playback(_id, renew: _playback?.token);
      if (!mounted) return;
      _playback = pb;
      await _player.play(pb.rendition(state.kbps).url);
      if (!mounted) return;
      _patch((s) => s.copyWith(playing: true, starting: false));
      _scheduleRenewal(pb);
      unawaited(_beat());
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(heartbeatEvery, (_) => _beat());
    } on Object catch (e) {
      _patch((s) => s.copyWith(starting: false, error: e));
    }
  }

  /// Renews the token shortly before it expires, so a long evening never cuts.
  void _scheduleRenewal(Playback pb) {
    _renewal?.cancel();
    var wait = pb.expiresAt.difference(DateTime.now()) - renewAhead;
    if (wait < const Duration(seconds: 10)) wait = const Duration(seconds: 10);
    _renewal = Timer(wait, () => unawaited(_renew()));
  }

  /// Same listener, fresh token; the player moves to the new URLs.
  Future<void> _renew() async {
    final old = _playback;
    if (old == null || !mounted || !state.playing) return;
    try {
      final pb = await _repo.playback(_id, renew: old.token);
      if (!mounted || !state.playing) return;
      _playback = pb;
      await _player.play(pb.rendition(state.kbps).url);
      if (!mounted) return;
      _scheduleRenewal(pb);
    } on Object {
      // Network hiccup: try again shortly; the current token is still valid
      // for a few minutes, and the server accepts a late renewal.
      if (mounted && state.playing) {
        _renewal?.cancel();
        _renewal =
            Timer(const Duration(seconds: 30), () => unawaited(_renew()));
      }
    }
  }

  void _onPlayerError() {
    if (!mounted) return;
    _heartbeat?.cancel();
    _renewal?.cancel();
    _patch(
        (s) => s.copyWith(playing: false, starting: false, audioError: true));
  }

  Future<void> _beat() async {
    final pb = _playback;
    if (pb == null || !mounted || !state.playing) return;
    try {
      await _repo.heartbeat(_id, pb.token);
    } on ApiException catch (e) {
      // Token refused (phone asleep past its expiry): renew now, same listener.
      if (e.statusCode == 401 && identical(pb, _playback)) await _renew();
    } on Object {
      // Counting is best effort: never interrupt listening for it.
    }
  }

  Future<void> stop() async {
    _heartbeat?.cancel();
    _renewal?.cancel();
    await _player.stop();
    _patch((s) => s.copyWith(playing: false));
  }

  Future<void> setQuality(int kbps) async {
    _patch((s) => s.copyWith(kbps: kbps));
    final pb = _playback;
    if (mounted && state.playing && pb != null) {
      try {
        await _player.play(pb.rendition(kbps).url);
      } on Object {
        _onPlayerError();
      }
    }
  }

  /// Silent: no sound, no animation. One light per person and per event.
  Future<void> light() async {
    if (state.lit) return;
    try {
      final lit = await _repo.light(_id);
      if (!mounted) return;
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
    _renewal?.cancel();
    unawaited(_errors?.cancel());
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
