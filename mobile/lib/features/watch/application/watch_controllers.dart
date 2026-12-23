import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;

import '../../../core/api/api_exception.dart';
import '../../../core/models/academy.dart';
import '../../../core/models/live.dart';
import '../../../core/models/watch.dart';
import '../../academy/data/academy_repository.dart';
import '../../live/data/live_player.dart';
import '../../../core/prefs/app_prefs.dart';
import '../data/watch_repository.dart';
import '../data/webrtc_live.dart';

// ====================================================================== feed
class FeedState {
  const FeedState({
    this.clips = const <WatchClip>[],
    this.loading = true,
    this.following = false,
    this.end = false,
    this.filter = const FeedFilter(),
    this.error,
  });

  final List<WatchClip> clips;
  final bool loading;
  final bool following;
  final bool end;
  final FeedFilter filter;
  final Object? error;

  FeedState copyWith({List<WatchClip>? clips, bool? loading, bool? following, bool? end, FeedFilter? filter,
          Object? error, bool clearError = false}) =>
      FeedState(
        clips: clips ?? this.clips,
        loading: loading ?? this.loading,
        following: following ?? this.following,
        end: end ?? this.end,
        filter: filter ?? this.filter,
        error: clearError ? null : (error ?? this.error),
      );
}

/// The home feed: published recitations, newest first (never by popularity).
class FeedController extends StateNotifier<FeedState> {
  /// The main feed; with [source], a fixed list (a creator's videos).
  FeedController(this._repo, {Future<List<WatchClip>> Function()? source, FeedFilter filter = const FeedFilter()})
      : _source = source,
        super(FeedState(filter: filter)) {
    unawaited(load());
  }

  final WatchRepository _repo;
  final Future<List<WatchClip>> Function()? _source;
  final Set<String> _viewed = <String>{};

  void _patch(FeedState Function(FeedState) f) {
    if (mounted) state = f(state);
  }

  Future<void> load({bool? following, FeedFilter? filter}) async {
    final f = following ?? state.following;
    final fl = filter ?? state.filter;
    _patch((s) => s.copyWith(loading: true, following: f, filter: fl, clearError: true));
    try {
      final src = _source;
      final clips = src != null ? await src() : await _repo.feed(following: f, filter: fl);
      _patch((s) => s.copyWith(clips: clips, loading: false, end: src != null || clips.length < 20));
    } on Object catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    }
  }

  Future<void> loadMore() async {
    if (state.loading || state.end || state.clips.isEmpty) return;
    final before = state.clips.last.publishedAt;
    if (before == null) return;
    _patch((s) => s.copyWith(loading: true));
    try {
      final more = await _repo.feed(following: state.following, before: before, filter: state.filter);
      _patch((s) => s.copyWith(clips: <WatchClip>[...s.clips, ...more], loading: false, end: more.length < 20));
    } on Object catch (e) {
      _patch((s) => s.copyWith(loading: false, error: e));
    }
  }

  void _replace(String id, WatchClip Function(WatchClip) f) =>
      _patch((s) => s.copyWith(clips: <WatchClip>[for (final c in s.clips) c.id == id ? f(c) : c]));

  Future<void> toggleLike(WatchClip c) async {
    final on = !c.likedByMe;
    _replace(c.id, (x) => x.copyWith(likedByMe: on, likes: x.likes + (on ? 1 : -1)));
    try {
      final n = await _repo.like(c.id, on: on);
      _replace(c.id, (x) => x.copyWith(likes: n));
    } on Object catch (e) {
      _replace(c.id, (x) => x.copyWith(likedByMe: !on, likes: c.likes));
      _patch((s) => s.copyWith(error: e));
    }
  }

  Future<void> toggleSave(WatchClip c) async {
    final on = !c.savedByMe;
    _replace(c.id, (x) => x.copyWith(savedByMe: on));
    try {
      await _repo.save(c.id, on: on);
    } on Object {
      _replace(c.id, (x) => x.copyWith(savedByMe: !on));
    }
  }

  Future<void> follow(WatchClip c) async {
    final on = !c.followingAuthor;
    _patch((s) => s.copyWith(clips: <WatchClip>[
          for (final x in s.clips) x.authorId == c.authorId ? x.copyWith(followingAuthor: on) : x
        ]));
    try {
      await _repo.follow(c.authorId, on: on);
    } on Object catch (e) {
      _patch((s) => s.copyWith(error: e));
    }
  }

  /// Sent once per clip after a few seconds of watching.
  Future<void> viewed(WatchClip c) async {
    if (!_viewed.add(c.id)) return;
    try {
      final n = await _repo.view(c.id);
      _replace(c.id, (x) => x.copyWith(views: n));
    } on Object {
      // best effort
    }
  }

  void commented(String id, int count) => _replace(id, (x) => x.copyWith(comments: count));
}

final feedControllerProvider =
    StateNotifierProvider.autoDispose<FeedController, FeedState>((ref) => FeedController(
          ref.watch(watchRepositoryProvider),
          // The reading chosen on first launch (Hafs, Warsh or both) is the feed's starting filter.
          filter: FeedFilter(riwaya: ref.read(appPrefsProvider).riwaya),
        ));

/// A team selection, played like the feed.
final collectionFeedProvider = StateNotifierProvider.autoDispose.family<FeedController, FeedState, String>((ref, id) {
  final repo = ref.watch(watchRepositoryProvider);
  return FeedController(repo, source: () => repo.collectionClips(id));
});

/// Surah names and verse counts for a reading (verified metadata).
final surahListProvider = FutureProvider.autoDispose.family<List<Surah>, String>(
  (ref, riwaya) => ref.watch(academyRepositoryProvider).surahs(riwaya),
);

final collectionsProvider =
    FutureProvider.autoDispose<List<ClipCollection>>((ref) => ref.watch(watchRepositoryProvider).collections());

final verifiedCreatorsProvider =
    FutureProvider.autoDispose<List<Creator>>((ref) => ref.watch(watchRepositoryProvider).verifiedCreators());

/// The Talents page: people and the videos they put there.
final talentsPageProvider =
    FutureProvider.autoDispose<List<TalentEntry>>((ref) => ref.watch(watchRepositoryProvider).talents());

typedef VerseKey = ({int surah, int first, int last, String riwaya, String lang});

/// The verses a clip recites, as a cache key. Null when the clip names no surah.
VerseKey? verseKeyOf(WatchClip c, String lang) {
  final s = c.surah;
  if (s == null) return null;
  final first = c.ayahFrom ?? 1;
  return (surah: s, first: first, last: c.ayahTo ?? first, riwaya: c.riwaya, lang: lang);
}

/// Verified text under a clip (Hafs only), cached per passage and language.
final clipVersesProvider = FutureProvider.autoDispose.family<VersePassage, VerseKey>((ref, k) {
  ref.keepAlive();
  return ref
      .watch(watchRepositoryProvider)
      .verses(surah: k.surah, first: k.first, last: k.last, riwaya: k.riwaya, lang: k.lang);
});

/// One clip opened from a shared link.
final singleClipFeedProvider = StateNotifierProvider.autoDispose.family<FeedController, FeedState, String>((ref, id) {
  final repo = ref.watch(watchRepositoryProvider);
  return FeedController(repo, source: () async => <WatchClip>[await repo.clip(id)]);
});

/// One creator's published videos, played like the feed.
final creatorFeedProvider = StateNotifierProvider.autoDispose.family<FeedController, FeedState, String>((ref, userId) {
  final repo = ref.watch(watchRepositoryProvider);
  return FeedController(repo, source: () => repo.creatorClips(userId));
});

/// Recitals on air or coming up, refreshed every 20 s (Live tab and the feed's badge).
final openRecitalsProvider = StreamProvider.autoDispose<List<Recital>>((ref) async* {
  final repo = ref.watch(watchRepositoryProvider);
  while (true) {
    try {
      yield await repo.recitals();
    } on Object {
      yield const <Recital>[];
    }
    await Future<void>.delayed(const Duration(seconds: 20));
  }
});

/// Invitations waiting for my answer (to the stage, a Surprise, or to co-host), checked every 15 s.
final invitationsProvider = StreamProvider.autoDispose<List<StageInvitation>>((ref) async* {
  final repo = ref.watch(watchRepositoryProvider);
  while (true) {
    try {
      yield await repo.invitations();
    } on Object {
      yield const <StageInvitation>[];
    }
    await Future<void>.delayed(const Duration(seconds: 15));
  }
});

final myRecitalsProvider = FutureProvider.autoDispose<List<Recital>>(
    (ref) => ref.watch(watchRepositoryProvider).recitals(scope: 'hosting'));

final myClipsProvider =
    FutureProvider.autoDispose<List<WatchClip>>((ref) => ref.watch(watchRepositoryProvider).myClips());

final creatorProvider = FutureProvider.autoDispose
    .family<Creator, String>((ref, id) => ref.watch(watchRepositoryProvider).creator(id));

final creatorClipsProvider = FutureProvider.autoDispose
    .family<List<WatchClip>, String>((ref, id) => ref.watch(watchRepositoryProvider).creatorClips(id));

// ====================================================================== recital
class RecitalViewState {
  const RecitalViewState({
    this.recital,
    this.speakers = const <Speaker>[],
    this.chat,
    this.audience = const <AudienceMember>[],
    this.audienceLoaded = false,
    this.removed = false,
    this.playing = false,
    this.starting = false,
    this.webrtc = false,
    this.highlights = const <Highlight>[],
    this.lightCount,
    this.error,
  });

  /// Strong moments marked live (staff only).
  final List<Highlight> highlights;

  /// Lights received in this live (every tap counts), mine included as soon as I tap.
  final int? lightCount;

  /// Playing the host's phone stream with WebRTC (picture and sound), not the HLS sound.
  final bool webrtc;
  final Recital? recital;
  final List<Speaker> speakers;
  final ChatPage? chat;
  final List<AudienceMember> audience; // staff only
  final bool audienceLoaded;

  /// The host took me out of this live.
  final bool removed;
  final bool playing;
  final bool starting;
  final Object? error;

  RecitalViewState copyWith({
    Recital? recital,
    List<Speaker>? speakers,
    ChatPage? chat,
    List<AudienceMember>? audience,
    bool? playing,
    bool? starting,
    bool? webrtc,
    List<Highlight>? highlights,
    int? lightCount,
    Object? error,
    bool clearError = false,
  }) =>
      RecitalViewState(
        highlights: highlights ?? this.highlights,
        lightCount: lightCount ?? this.lightCount,
        webrtc: webrtc ?? this.webrtc,
        recital: recital ?? this.recital,
        speakers: speakers ?? this.speakers,
        chat: chat ?? this.chat,
        audience: audience ?? this.audience,
        audienceLoaded: audienceLoaded || audience != null,
        removed: removed,
        playing: playing ?? this.playing,
        starting: starting ?? this.starting,
        error: clearError ? null : (error ?? this.error),
      );

  List<Speaker> get onStage => speakers.where((s) => s.status == SpeakStatus.onStage).toList();
  List<Speaker> get requests =>
      speakers.where((s) => s.status == SpeakStatus.pending || s.status == SpeakStatus.invited).toList();
}

/// One recital, for the audience and for the host's control room (régie):
/// polling, sound (simulated stream: a test tone, never a voice), heartbeats,
/// Light, stage, chat; host and moderator actions.
class RecitalController extends StateNotifier<RecitalViewState> {
  RecitalController(this._id, this._repo, this._player, [this._viewer]) : super(const RecitalViewState()) {
    unawaited(refresh());
    _poll = Timer.periodic(pollEvery, (_) => refresh());
    _errors = _player.errors.listen((_) => _patch((s) => s.copyWith(playing: false, starting: false)));
    _rtcErrors = _viewer?.errors.listen((_) => _patch((s) => s.copyWith(playing: false, starting: false)));
  }

  final WhepViewer? _viewer;
  StreamSubscription<Object>? _rtcErrors;

  /// The host's picture and sound when playing with WebRTC.
  MediaStream? get remote => _viewer?.remote;

  static const pollEvery = Duration(seconds: 4);
  static const heartbeatEvery = Duration(seconds: 30);
  static const kbps = 48;

  final String _id;
  final WatchRepository _repo;
  final LivePlayer _player;
  Timer? _poll;
  Timer? _heartbeat;
  StreamSubscription<Object>? _errors;
  Playback? _playback;
  bool _busy = false;

  void _patch(RecitalViewState Function(RecitalViewState) f) {
    if (mounted) state = f(state);
  }

  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      var r = await _repo.recital(_id);
      // Away for a while (phone asleep, no network): my place was given back. I take one again.
      final had = state.recital?.mySeat == SeatState.seated;
      if (had && !_left && r.onAir && !r.inside && r.mySeat == null) r = await _repo.join(_id);
      _patch((s) => s.copyWith(recital: r, lightCount: _count(r.sparkles)));
      if (r.inside) {
        final results = await Future.wait<Object>(<Future<Object>>[
          _repo.speakers(_id),
          _repo.chat(_id),
          if (r.canModerate) _repo.audience(_id),
          if (r.canModerate) _repo.highlights(_id),
        ]);
        _patch((s) => s.copyWith(
              speakers: results[0] as List<Speaker>,
              chat: results[1] as ChatPage,
              audience: r.canModerate ? results[2] as List<AudienceMember> : null,
              highlights: r.canModerate ? results[3] as List<Highlight> : null,
            ));
      }
      if (mounted && !r.onAir && state.playing) await stop();
    } on Object catch (e) {
      final wasInside = state.recital?.inside ?? false;
      if (wasInside && !_left && ApiException.from(e).statusCode == 404) {
        await _takenOut(e);
      } else {
        _patch((s) => s.copyWith(error: e));
      }
    } finally {
      _busy = false;
    }
  }

  bool _left = false; // I left by myself (a live by invitation then no longer answers)

  /// The live no longer exists for me: no picture, no sound, nothing more to ask.
  Future<void> _takenOut(Object e) async {
    _poll?.cancel();
    if (mounted) state = RecitalViewState(removed: true, error: e);
    await stop();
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

  Future<void> join({String? code}) {
    _left = false;
    return _act(() => _repo.join(_id, inviteCode: code));
  }

  Future<void> leave() async {
    _left = true;
    await stop();
    await _act(() => _repo.leave(_id));
  }

  Future<void> play() async {
    if (state.playing || state.starting) return;
    _patch((s) => s.copyWith(starting: true, clearError: true));
    try {
      final pb = await _repo.playback(_id, renew: _playback?.token);
      if (!mounted) return;
      _playback = pb;
      final rtc = pb.webrtcUrl;
      if (rtc != null && _viewer != null) {
        await _viewer.play(rtc);
      } else {
        await _player.play(pb.rendition(kbps).url);
      }
      _patch((s) => s.copyWith(playing: true, starting: false, webrtc: rtc != null && _viewer != null));
      unawaited(_beat());
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(heartbeatEvery, (_) => _beat());
    } on Object catch (e) {
      _patch((s) => s.copyWith(starting: false, error: e));
    }
  }

  Future<void> _beat() async {
    final pb = _playback;
    if (pb == null || !mounted || !state.playing) return;
    try {
      await _repo.heartbeat(_id, pb.token);
    } on ApiException {
      // counting is best effort
    }
  }

  Future<void> stop() async {
    _heartbeat?.cancel();
    await _player.stop();
    await _viewer?.stop();
    _patch((s) => s.copyWith(playing: false, webrtc: false));
  }

  /// Host only: where to send the recital (read when needed, never kept).
  Future<RecitalIngest> ingest() => _repo.ingest(_id);

  /// Tells the others what I turned on while sending.
  Future<void> setMedia(bool mic, bool camera) => _repo.setMedia(_id, mic: mic, camera: camera);

  /// A guest on stage: where to send my camera and microphone.
  Future<GuestIngest> guestIngest() => _repo.guestIngest(_id);

  /// The total to show: never lower than what is on screen (an answer can arrive late), with my
  /// taps the server has not counted yet.
  int? _count(int? total) =>
      total == null ? null : math.max(total + _pendingTaps + _sentTaps, state.lightCount ?? 0);

  int _pendingTaps = 0;
  int _sentTaps = 0; // sent, not yet confirmed
  int _myTaps = 0;
  Timer? _tapFlush;

  /// Taps on the Light button from this phone since it opened the live (its own lights are
  /// already shown: not counted twice when the total comes back).
  int get myTaps => _myTaps;

  /// A tap on the Light button: lights my Light once and adds lights that twinkle for everyone.
  /// Taps are gathered and sent together about once a second.
  void light() {
    if (!(state.recital?.onAir ?? false)) return;
    if (_pendingTaps >= maxTapsPerBatch) return; // more in one second is not a finger
    _pendingTaps++;
    _myTaps++;
    _patch((s) => s.copyWith(lightCount: (s.lightCount ?? 0) + 1));
    _tapFlush ??= Timer(lightBatch, () => unawaited(_flushTaps()));
  }

  static const maxTapsPerBatch = 50;
  static const lightBatch = Duration(milliseconds: 900);

  Future<void> _flushTaps() async {
    _tapFlush = null;
    final n = _pendingTaps;
    if (n == 0) return;
    _pendingTaps = 0;
    _sentTaps += n;
    final wasLit = state.recital?.litByMe ?? false;
    try {
      final total = await _repo.light(_id, taps: n);
      _sentTaps -= n;
      _patch((s) => s.copyWith(lightCount: _count(total)));
    } on Object catch (e) {
      _sentTaps -= n;
      _patch((s) => s.copyWith(error: e, lightCount: math.max(0, (s.lightCount ?? 0) - n))); // not counted
      return;
    }
    if (!wasLit) await refresh();
  }
  Future<void> askToSpeak({String note = '', bool forMinor = false}) =>
      _act(() => _repo.askToSpeak(_id, note: note, forMinor: forMinor));
  Future<void> acceptInvitation({bool forMinor = false}) =>
      _act(() => _repo.acceptInvitation(_id, forMinor: forMinor));
  Future<void> acceptCohost() => _act(() => _repo.acceptCohost(_id));
  Future<void> leaveCohost() => _act(() => _repo.removeCohost(_id));
  Future<void> stopSpeaking() => _act(() => _repo.stopSpeaking(_id));

  Future<bool> sendChat(String body) async {
    _patch((s) => s.copyWith(clearError: true));
    try {
      await _repo.sendChat(_id, body);
      await refresh();
      return true;
    } on Object catch (e) {
      _patch((s) => s.copyWith(error: e));
      return false;
    }
  }

  Future<void> deleteChat(String messageId) => _act(() => _repo.deleteChat(_id, messageId));

  // host and moderators
  Future<void> start() => _act(() => _repo.start(_id));
  Future<void> end() async {
    await stop();
    await _act(() => _repo.end(_id));
  }

  Future<void> setRecitation(bool active) => _act(() => _repo.setRecitation(_id, active: active));
  Future<void> decide(Speaker s, String action) => _act(() => _repo.decideSpeaker(_id, s.id, action));
  Future<void> invite(String userId) => _act(() => _repo.inviteSpeaker(_id, userId));
  Future<void> ban(String userId) => _act(() => _repo.ban(_id, userId));
  Future<List<TakenOut>> takenOut() => _repo.bans(_id);
  Future<void> letBack(String userId) => _act(() => _repo.unban(_id, userId));
  Future<void> makeModerator(String userId) => _act(() => _repo.addModerator(_id, userId));
  Future<void> settings(Map<String, dynamic> changes) => _act(() => _repo.settings(_id, changes));
  Future<void> newInviteCode() => _act(() => _repo.newInviteCode(_id));

  // main stage
  Future<void> inviteCohost(String userId) => _act(() => _repo.inviteCohost(_id, userId));
  Future<void> removeCohost() => _act(() => _repo.removeCohost(_id));
  Future<List<SurpriseCandidate>> surpriseCandidates() => _repo.surpriseCandidates(_id);
  Future<void> surprise(String userId) => _act(() => _repo.surprise(_id, userId));
  Future<void> markHighlight(String title) => _act(() => _repo.markHighlight(_id, title));

  @override
  void dispose() {
    _poll?.cancel();
    _heartbeat?.cancel();
    _tapFlush?.cancel();
    unawaited(_errors?.cancel());
    unawaited(_rtcErrors?.cancel());
    unawaited(_player.stop());
    unawaited(_viewer?.stop());
    super.dispose();
  }
}

final recitalControllerProvider =
    StateNotifierProvider.autoDispose.family<RecitalController, RecitalViewState, String>(
  (ref, id) => RecitalController(
      id, ref.watch(watchRepositoryProvider), ref.watch(livePlayerProvider), ref.watch(whepViewerProvider)),
);
