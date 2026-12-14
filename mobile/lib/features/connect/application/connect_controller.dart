import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/models/connect.dart';
import '../../../core/models/live.dart';
import '../../live/data/live_player.dart';
import '../data/connect_repository.dart';

// ---------------------------------------------------------------- home
class ConnectHomeState {
  const ConnectHomeState({
    this.loading = true,
    this.profile,
    this.myRooms = const <Room>[],
    this.discover = const <Room>[],
    this.lives = const <RoomLive>[],
    this.error,
  });

  final bool loading;

  /// Null until the person joins the community (18+, rules accepted).
  final ConnectProfile? profile;
  final List<Room> myRooms;

  /// Public rooms I am not in, by name.
  final List<Room> discover;
  final List<RoomLive> lives;
  final Object? error;

  ConnectHomeState copyWith({
    bool? loading,
    ConnectProfile? profile,
    List<Room>? myRooms,
    List<Room>? discover,
    List<RoomLive>? lives,
    Object? error,
    bool clearError = false,
  }) =>
      ConnectHomeState(
        loading: loading ?? this.loading,
        profile: profile ?? this.profile,
        myRooms: myRooms ?? this.myRooms,
        discover: discover ?? this.discover,
        lives: lives ?? this.lives,
        error: clearError ? null : (error ?? this.error),
      );
}

class ConnectHomeController extends StateNotifier<ConnectHomeState> {
  ConnectHomeController(this._repo) : super(const ConnectHomeState()) {
    unawaited(load());
  }

  final ConnectRepository _repo;

  void _patch(ConnectHomeState Function(ConnectHomeState) f) {
    if (mounted) state = f(state);
  }

  Future<void> load() async {
    try {
      final profile = await _repo.profile();
      if (profile == null || profile.banned) {
        _patch((s) => ConnectHomeState(loading: false, profile: profile));
        return;
      }
      final results = await Future.wait<Object>(<Future<Object>>[
        _repo.myRooms(),
        _repo.discover(),
        _repo.livesFeed(),
      ]);
      final mine = results[0] as List<Room>;
      final ids = <String>{for (final r in mine) r.id};
      _patch((s) => s.copyWith(
            loading: false,
            profile: profile,
            myRooms: mine,
            discover: (results[1] as List<Room>)
                .where((r) => !ids.contains(r.id))
                .toList(),
            lives: results[2] as List<RoomLive>,
            clearError: true,
          ));
    } catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    }
  }

  Future<T?> _run<T>(Future<T> Function() f) async {
    _patch((s) => s.copyWith(clearError: true));
    try {
      final out = await f();
      await load();
      return out;
    } catch (e) {
      _patch((s) => s.copyWith(error: e));
      return null;
    }
  }

  Future<bool> joinCommunity(
          {required String displayName, required String region}) async =>
      await _run(() =>
          _repo.join(displayName: displayName, region: region, adult: true)) !=
      null;

  Future<Room?> createRoom(
          {required String kind,
          required String name,
          required String language,
          bool isPrivate = false}) =>
      _run(() => _repo.createRoom(
          kind: kind, name: name, language: language, isPrivate: isPrivate));

  Future<Room?> joinByCode(String code) => _run(() => _repo.joinByCode(code));
}

final connectHomeControllerProvider =
    StateNotifierProvider.autoDispose<ConnectHomeController, ConnectHomeState>(
  (ref) => ConnectHomeController(ref.watch(connectRepositoryProvider)),
);

// ---------------------------------------------------------------- room
class RoomState {
  const RoomState({
    this.loading = true,
    this.room,
    this.posts = const <Post>[],
    this.lives = const <RoomLive>[],
    this.error,
  });

  final bool loading;
  final Room? room;
  final List<Post> posts;
  final List<RoomLive> lives;
  final Object? error;

  RoomState copyWith({
    bool? loading,
    Room? room,
    List<Post>? posts,
    List<RoomLive>? lives,
    Object? error,
    bool clearError = false,
  }) =>
      RoomState(
        loading: loading ?? this.loading,
        room: room ?? this.room,
        posts: posts ?? this.posts,
        lives: lives ?? this.lives,
        error: clearError ? null : (error ?? this.error),
      );
}

class RoomController extends StateNotifier<RoomState> {
  RoomController(this._id, this._repo) : super(const RoomState()) {
    unawaited(load());
  }

  final String _id;
  final ConnectRepository _repo;

  void _patch(RoomState Function(RoomState) f) {
    if (mounted) state = f(state);
  }

  Future<void> load() async {
    try {
      final room = await _repo.room(_id);
      final canRead = room.isMember || !room.isPrivate;
      final results = await Future.wait<Object>(<Future<Object>>[
        if (canRead) _repo.posts(_id) else Future<Object>.value(<Post>[]),
        _repo.roomLives(_id),
      ]);
      _patch((s) => s.copyWith(
            loading: false,
            room: room,
            posts: results[0] as List<Post>,
            lives: results[1] as List<RoomLive>,
            clearError: true,
          ));
    } catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    }
  }

  Future<bool> _run(Future<void> Function() f) async {
    _patch((s) => s.copyWith(clearError: true));
    try {
      await f();
      await load();
      return true;
    } catch (e) {
      _patch((s) => s.copyWith(error: e));
      return false;
    }
  }

  Future<bool> join() => _run(() => _repo.joinRoom(_id));
  Future<bool> leave() => _run(() => _repo.leave(_id));
  Future<bool> write(String body) => _run(() => _repo.writePost(_id, body));
  Future<bool> deletePost(String postId) =>
      _run(() => _repo.deletePost(postId));
  Future<bool> removePost(String postId) =>
      _run(() => _repo.removePost(postId));
  Future<bool> toggleLike(Post p) =>
      _run(() => _repo.likePost(p.id, like: !p.likedByMe));
  Future<bool> report(String targetType, String targetId, String reason) =>
      _run(() => _repo.report(targetType, targetId, reason));
  Future<bool> planLive(
          {required String title,
          required DateTime at,
          bool featuresMinor = false}) =>
      _run(() => _repo.planLive(_id,
          title: title, at: at, featuresMinor: featuresMinor));
}

final roomControllerProvider =
    StateNotifierProvider.autoDispose.family<RoomController, RoomState, String>(
  (ref, id) => RoomController(id, ref.watch(connectRepositoryProvider)),
);

// ---------------------------------------------------------------- live
class RoomLiveViewState {
  const RoomLiveViewState({
    this.live,
    this.playing = false,
    this.starting = false,
    this.audioError = false,
    this.error,
  });

  final RoomLive? live;
  final bool playing;
  final bool starting;
  final bool audioError;
  final Object? error;

  RoomLiveViewState copyWith({
    RoomLive? live,
    bool? playing,
    bool? starting,
    bool? audioError,
    Object? error,
    bool clearError = false,
  }) =>
      RoomLiveViewState(
        live: live ?? this.live,
        playing: playing ?? this.playing,
        starting: starting ?? this.starting,
        audioError: audioError ?? this.audioError,
        error: clearError ? null : (error ?? this.error),
      );
}

/// A live hosted in a room: polling, audio (48 kb/s, plays on 3G),
/// heartbeats, Light and likes. Host actions: start, recitation, end.
class RoomLiveController extends StateNotifier<RoomLiveViewState> {
  RoomLiveController(this._id, this._repo, this._player)
      : super(const RoomLiveViewState()) {
    unawaited(refresh());
    _poll = Timer.periodic(pollEvery, (_) => refresh());
    _errors = _player.errors.listen((_) => _onPlayerError());
  }

  static const pollEvery = Duration(seconds: 5);
  static const heartbeatEvery = Duration(seconds: 30);
  static const renewAhead = Duration(minutes: 5);
  static const kbps = 48;

  final String _id;
  final ConnectRepository _repo;
  final LivePlayer _player;
  Timer? _poll;
  Timer? _heartbeat;
  Timer? _renewal;
  StreamSubscription<Object>? _errors;
  Playback? _playback;

  void _patch(RoomLiveViewState Function(RoomLiveViewState) f) {
    if (mounted) state = f(state);
  }

  Future<void> refresh() async {
    try {
      final live = await _repo.live(_id);
      _patch((s) => s.copyWith(live: live, clearError: true));
      if (mounted && !live.onAir && state.playing) await stop();
    } on Object catch (e) {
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
      await _player.play(pb.rendition(kbps).url);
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

  void _scheduleRenewal(Playback pb) {
    _renewal?.cancel();
    var wait = pb.expiresAt.difference(DateTime.now()) - renewAhead;
    if (wait < const Duration(seconds: 10)) wait = const Duration(seconds: 10);
    _renewal = Timer(wait, () => unawaited(_renew()));
  }

  Future<void> _renew() async {
    final old = _playback;
    if (old == null || !mounted || !state.playing) return;
    try {
      final pb = await _repo.playback(_id, renew: old.token);
      if (!mounted || !state.playing) return;
      _playback = pb;
      await _player.play(pb.rendition(kbps).url);
      if (mounted) _scheduleRenewal(pb);
    } on Object {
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

  Future<void> _act(Future<void> Function() f) async {
    _patch((s) => s.copyWith(clearError: true));
    try {
      await f();
    } on Object catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
    await refresh();
  }

  /// Silent: no sound, no animation; allowed during a recitation.
  Future<void> light() => _act(() => _repo.light(_id));

  /// Not offered during a recitation.
  Future<void> toggleLike() async {
    final l = state.live;
    if (l == null || l.recitationActive) return;
    await _act(() => _repo.likeLive(_id, like: !l.likedByMe));
  }

  Future<void> start() => _act(() => _repo.startLive(_id));
  Future<void> end() => _act(() => _repo.endLive(_id));
  Future<void> setRecitation(bool active) =>
      _act(() => _repo.setRecitation(_id, active: active));
  Future<void> report(String reason) =>
      _act(() => _repo.report('live', _id, reason));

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

final roomLiveControllerProvider = StateNotifierProvider.autoDispose
    .family<RoomLiveController, RoomLiveViewState, String>(
  (ref, id) => RoomLiveController(
    id,
    ref.watch(connectRepositoryProvider),
    ref.watch(livePlayerProvider),
  ),
);
