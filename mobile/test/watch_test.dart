import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/router/routes.dart';
import 'package:go_router/go_router.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/models/academy.dart';
import 'package:nafar/core/models/connect.dart' show ConnectProfile;
import 'package:nafar/core/models/watch.dart';
import 'package:nafar/features/academy/data/academy_repository.dart';
import 'package:nafar/features/connect/data/connect_repository.dart';
import 'package:nafar/features/live/data/live_player.dart';
import 'package:nafar/features/talents/data/tus_uploader.dart';
import 'package:nafar/features/watch/application/on_air.dart';
import 'package:nafar/features/watch/application/watch_controllers.dart';
import 'package:nafar/features/watch/data/watch_repository.dart';
import 'package:nafar/features/watch/data/webrtc_live.dart';
import 'package:nafar/core/models/live.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream;
import 'package:nafar/features/watch/presentation/create_recital_screen.dart';
import 'package:nafar/features/watch/presentation/explore_screen.dart';
import 'package:nafar/features/watch/presentation/feed_screen.dart';
import 'package:nafar/features/watch/presentation/live_hub_screen.dart';
import 'package:nafar/features/watch/presentation/live_lights.dart';
import 'package:nafar/features/watch/presentation/live_people.dart';
import 'package:nafar/features/watch/presentation/on_air_bubble.dart';
import 'package:nafar/features/watch/presentation/live_stage_screen.dart';
import 'package:nafar/features/watch/presentation/post_clip_screen.dart';
import 'package:nafar/features/watch/presentation/recital_screen.dart';
import 'package:nafar/features/watch/presentation/regie_screen.dart';
import 'package:nafar/features/watch/presentation/talent_stage_screen.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'package:nafar/core/auth/token_storage.dart';
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/core/theme/tokens.dart';

import 'helpers.dart';

// All data below is fictional.
WatchClip _clip(String id, {bool minor = false, int likes = 3}) =>
    WatchClip.fromJson(_clipJson(id, minor: minor, likes: likes));

Map<String, dynamic> _clipJson(String id, {bool minor = false, int likes = 3}) => <String, dynamic>{
      'id': id,
      'author_id': 'u-$id',
      'author_name': 'Moussa Démo',
      'title': 'Al-Mulk (démo $id)',
      'riwaya': 'hafs',
      'surah': 67,
      'surah_name': 'Al-Mulk',
      'ayah_from': 1,
      'ayah_to': 5,
      'region': 'Thiès',
      'features_minor': minor,
      'audio_only': minor,
      'status': 'published',
      'video_url': minor ? null : 'https://example.test/v.mp4',
      'views': 12,
      'likes': likes,
      'comments': 0,
    };

Recital _recital({
  String status = 'live',
  bool recitation = false,
  String? seat = 'seated',
  bool host = false,
  int capacity = 50,
  int? taken = 10,
  bool simulated = true,
  String broadcast = 'phone',
  bool keepReplay = false,
  String? replayClip,
  Map<String, dynamic> extra = const <String, dynamic>{},
  String? replayState,
}) =>
    Recital.fromJson(<String, dynamic>{
      'id': 'rc1',
      'host_id': 'h1',
      'host_name': 'Awa Démo',
      'title': 'Veillée Al-Kahf (démo)',
      'scheduled_at': '2027-01-01T20:00:00Z',
      'riwaya': 'hafs',
      'audience': 'invite',
      'capacity': capacity,
      'seats_taken': taken,
      'waiting': 2,
      'speak_policy': 'request',
      'status': status,
      'recitation_active': recitation,
      'entries_closed': false,
      'slow_mode_s': 0,
      'blocked_words': host ? <String>[] : null,
      'invite_code': host ? 'ABCD2345' : null,
      'lights': 4,
      'my_seat': seat,
      'can_host': host,
      'can_moderate': host,
      'simulated': simulated,
      'broadcast': broadcast,
      'keep_replay': keepReplay,
      'replay_clip_id': replayClip,
      'replay_state': replayState,
      ...extra,
    });

class FakeWatchRepository extends WatchRepository {
  FakeWatchRepository() : super(Dio());

  final calls = <String>[];
  List<WatchClip> clips = <WatchClip>[_clip('a'), _clip('b', minor: true)];
  Recital recitalValue = _recital();
  List<Speaker> speakersValue = const <Speaker>[];
  ChatPage chatValue = const ChatPage(paused: false, slowModeS: 0, messages: <ChatMessage>[]);

  FeedFilter? lastFilter;

  @override
  Future<List<TalentEntry>> talents({DateTime? before}) async => <TalentEntry>[
        TalentEntry.fromJson(<String, dynamic>{
          'creator': <String, dynamic>{'user_id': 'u-a', 'display_name': 'Demba Démo', 'region': 'Dakar'},
          'clips': <dynamic>[_clipJson('a')],
          'latest_at': '2026-12-22T08:00:00Z',
        }),
      ];

  @override
  Future<(WatchClip, String)> createClip({
    required String title,
    required String riwaya,
    required int length,
    String description = '',
    int? surah,
    int? ayahFrom,
    int? ayahTo,
    bool featuresMinor = false,
    bool private = false,
    bool inTalents = false,
  }) async {
    calls.add('post:$title:talents=$inTalents');
    throw StateError('no server in tests');
  }

  @override
  Future<List<WatchClip>> feed(
      {bool following = false, String? riwaya, DateTime? before, FeedFilter filter = const FeedFilter()}) async {
    lastFilter = filter;
    return before == null ? clips : <WatchClip>[];
  }

  @override
  Future<VersePassage> verses(
          {required int surah,
          required int first,
          required int last,
          required String riwaya,
          required String lang}) async =>
      VersePassage.fromJson(<String, dynamic>{
        'surah': surah,
        'name_ar': 'الملك',
        'name_translit': 'Al-Mulk',
        'available': riwaya == 'hafs',
        'source': 'test',
        'verses': <dynamic>[
          if (riwaya == 'hafs')
            for (var n = first; n <= last; n++)
              <String, dynamic>{'number': n, 'text': 'تَبَٰرَكَ ٱلَّذِي', 'translation': 'Béni soit (verset $n)'},
        ],
      });

  @override
  Future<int> like(String id, {required bool on}) async {
    calls.add('like:$id:$on');
    return on ? 4 : 3;
  }

  @override
  Future<int> view(String id) async => 13;

  @override
  Future<List<ClipCollection>> collections() async => <ClipCollection>[
        ClipCollection(id: 'col1', title: 'Talents découverts (démo)', description: '', clips: 2, preview: clips),
      ];

  @override
  Future<List<WatchClip>> collectionClips(String id) async => clips;

  @override
  Future<List<Creator>> verifiedCreators() async => <Creator>[
        Creator.fromJson(const <String, dynamic>{'user_id': 'u-a', 'display_name': 'Moussa Démo', 'verified': true}),
      ];

  @override
  Future<List<WatchClip>> myClips() async => <WatchClip>[];

  @override
  Future<Recital> recital(String id) async {
    if (gone) throw const ApiException(message: 'not found', statusCode: 404, code: 'not_found');
    return recitalValue;
  }

  /// The host took me out: the live no longer exists for me.
  bool gone = false;

  @override
  Future<List<Speaker>> speakers(String id) async => speakersValue;

  @override
  Future<ChatPage> chat(String id) async => chatValue;

  @override
  Future<List<AudienceMember>> audience(String id) async => audienceValue;

  List<AudienceMember> audienceValue = const <AudienceMember>[];
  List<TakenOut> outValue = <TakenOut>[];

  @override
  Future<void> ban(String id, String userId, {String reason = ''}) async {
    calls.add('ban:$userId');
    final m = audienceValue.firstWhere((x) => x.userId == userId);
    outValue = <TakenOut>[...outValue, TakenOut(userId: userId, displayName: m.displayName)];
    audienceValue = audienceValue.where((x) => x.userId != userId).toList();
  }

  @override
  Future<List<TakenOut>> bans(String id) async => outValue;

  @override
  Future<void> unban(String id, String userId) async {
    calls.add('unban:$userId');
    outValue = <TakenOut>[];
  }

  @override
  Future<Recital> join(String id, {String? inviteCode}) async {
    calls.add('join');
    return recitalValue = afterJoin ?? recitalValue;
  }

  @override
  Future<void> decideSpeaker(String id, String requestId, String action) async =>
      calls.add('decide:$requestId:$action');

  @override
  Future<Recital> settings(String id, Map<String, dynamic> changes) async {
    calls.add('settings:$changes');
    return recitalValue;
  }

  @override
  Future<Recital> createRecital({
    required String title,
    required DateTime scheduledAt,
    required String riwaya,
    required RecitalAudience audience,
    required int capacity,
    required SpeakPolicy speakPolicy,
    String description = '',
    String broadcast = 'phone',
    bool keepReplay = false,
  }) async {
    calls.add('create:$title:$capacity:${audience.wire}:${speakPolicy.wire}');
    calls.add('broadcast:$broadcast:$keepReplay');
    return recitalValue;
  }

  Playback? playbackValue;

  @override
  Future<Playback> playback(String id, {String? renew}) async => playbackValue!;

  @override
  Future<void> heartbeat(String id, String token) async {}

  List<Highlight> highlightsValue = const <Highlight>[];
  List<StageInvitation> invitationsValue = const <StageInvitation>[];
  List<SurpriseCandidate> candidatesValue = const <SurpriseCandidate>[];

  @override
  Future<List<Highlight>> highlights(String id) async => highlightsValue;

  @override
  Future<List<SurpriseCandidate>> surpriseCandidates(String id) async => candidatesValue;

  @override
  Future<void> surprise(String id, String userId, {String note = ''}) async => calls.add('surprise:$userId');

  @override
  Future<void> markHighlight(String id, String title) async => calls.add('highlight:$title');

  @override
  Future<void> inviteCohost(String id, String userId) async => calls.add('cohost:$userId');

  @override
  Future<void> acceptCohost(String id) async => calls.add('cohost-accept');

  @override
  Future<void> removeCohost(String id) async => calls.add('cohost-remove');

  @override
  Future<void> acceptInvitation(String id, {bool forMinor = false}) async => calls.add('accept:$forMinor');

  @override
  Future<GuestIngest> guestIngest(String id) async {
    calls.add('guestIngest');
    return GuestIngest(webrtcUrl: 'https://example.test/GUEST/whip', cameraAllowed: !guestIsChild);
  }

  bool guestIsChild = false;

  @override
  Future<void> stopSpeaking(String id) async => calls.add('stopSpeaking');

  @override
  Future<void> setMedia(String id, {required bool mic, required bool camera}) async =>
      calls.add('media:mic=$mic:camera=$camera');

  Recital? afterJoin;

  /// Until the person gave their name and accepted the rules.
  bool profileMissing = false;
  void _member() {
    if (profileMissing) {
      throw const ApiException(message: 'profile', statusCode: 403, code: 'connect_profile_required');
    }
  }

  @override
  Future<void> sendChat(String id, String body) async {
    _member();
    calls.add('chat:$body');
  }

  int sparklesValue = 0;

  @override
  Future<int?> light(String id, {int taps = 1}) async {
    calls.add('light:$taps');
    return sparklesValue += taps;
  }

  @override
  Future<void> askToSpeak(String id, {String note = '', bool forMinor = false}) async {
    _member();
    calls.add('ask:$note:$forMinor');
  }

  @override
  Future<void> end(String id) async => calls.add('end');

  @override
  Future<RecitalIngest> ingest(String id) async {
    calls.add('ingest');
    return RecitalIngest.fromJson(const <String, dynamic>{
      'webrtc_url': 'https://example.test/SECRET/webRTC/publish',
      'rtmps_url': 'rtmps://example.test/live/',
      'rtmps_key': 'SECRETKEY',
      'srt_url': '',
      'srt_stream_id': '',
      'srt_passphrase': '',
    });
  }
}

class FakePublisher implements WhipPublisher {
  final calls = <String>[];
  @override
  MediaStream? get preview => null;
  @override
  Stream<Object> get errors => const Stream<Object>.empty();
  @override
  Future<void> open({required bool camera}) async => calls.add('open:$camera');
  @override
  Future<void> publish(String? whipUrl) async => calls.add('publish:$whipUrl');
  @override
  Future<void> setMicMuted(bool muted) async => calls.add('mute:$muted');
  bool noBackCamera = false;
  bool audioOnly = false;
  @override
  Future<bool> setCamera({required bool on, required bool front}) async {
    calls.add('camera:${on ? (front ? 'front' : 'back') : 'off'}');
    if (noBackCamera && !front) throw 'Unable to getUserMedia: NotFoundError';
    final again = on && audioOnly;
    if (again) audioOnly = false;
    return again;
  }
  @override
  Future<void> stop() async => calls.add('stop');
}

/// A sender whose network can be cut, and that fails [failures] times before coming back.
class CutPublisher extends FakePublisher {
  final cuts = StreamController<Object>.broadcast(sync: true);
  int failures = 0;
  @override
  Stream<Object> get errors => cuts.stream;
  @override
  Future<void> publish(String? whipUrl) async {
    await super.publish(whipUrl);
    if (calls.where((c) => c.startsWith('publish')).length > 1 && failures-- > 0) throw StateError('no network');
  }
}

class _Community extends ConnectRepository {
  _Community(this.watch) : super(Dio());
  final FakeWatchRepository watch;

  @override
  Future<ConnectProfile?> profile() async => const ConnectProfile(displayName: 'Moussa', region: '', banned: false);

  @override
  Future<ConnectProfile> join({required String displayName, required String region, required bool adult}) async {
    watch.calls.add('profile:$displayName:$adult');
    watch.profileMissing = false;
    return ConnectProfile(displayName: displayName, region: region, banned: false);
  }
}

class FakeViewer implements WhepViewer {
  final calls = <String>[];
  @override
  MediaStream? get remote => null;
  @override
  Stream<Object> get errors => const Stream<Object>.empty();
  @override
  Future<void> play(String whepUrl) async => calls.add('play:$whepUrl');
  @override
  Future<void> stop() async => calls.add('stop');
}

class _Academy extends AcademyRepository {
  _Academy() : super(Dio());

  @override
  Future<List<Surah>> surahs(String riwaya) async =>
      const <Surah>[Surah(number: 1, nameAr: 'الفاتحة', nameTranslit: 'Al-Fatiha', ayahs: 7)];
}

class _Player implements LivePlayer {
  @override
  Stream<Object> get errors => const Stream<Object>.empty();
  @override
  Future<void> play(String url) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class _Bytes implements UploadSource {
  @override
  int get length => 2048;
  @override
  Future<Uint8List> read(int offset, int length) async => Uint8List(length);
}

List<Override> testOverrides(FakeWatchRepository repo) => <Override>[
      watchRepositoryProvider.overrideWithValue(repo),
      connectRepositoryProvider.overrideWithValue(_Community(repo)),
      academyRepositoryProvider.overrideWithValue(_Academy()),
      livePlayerProvider.overrideWithValue(_Player()),
      clipPlayerFactoryProvider.overrideWithValue((_) => null),
      openRecitalsProvider.overrideWith((ref) => Stream<List<Recital>>.value(<Recital>[_recital()])),
      invitationsProvider.overrideWith((ref) => Stream<List<StageInvitation>>.value(repo.invitationsValue)),
    ];

Future<void> _pump(WidgetTester tester, Widget child, FakeWatchRepository repo,
    {Locale locale = const Locale('fr'), List<Override> extra = const <Override>[]}) async {
  tester.view.physicalSize = const Size(900, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(child, locale: locale, overrides: <Override>[...testOverrides(repo), ...extra]));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('feed: recitation pages, like, live badge, child clip is sound only', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const FeedScreen(), repo);
    expect(find.text('Al-Mulk (démo a)'), findsOneWidget);
    expect(find.byKey(const Key('feed-live-badge')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clip-like')).first);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('like:a:true'));
    expect(find.text('4'), findsWidgets);

    await tester.drag(find.byKey(const Key('feed-pages')), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('Al-Mulk (démo b)'), findsOneWidget);
    expect(find.text('Son seul'), findsOneWidget);
  });

  testWidgets('recital: during the recitation, chat waits and the counter is hidden', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(recitation: true, taken: null)
      ..chatValue = const ChatPage(paused: true, slowModeS: 0, messages: <ChatMessage>[]);
    await _pump(tester, const RecitalScreen(recitalId: 'rc1', enter: false), repo);
    expect(find.byKey(const Key('recital-chat-paused')), findsOneWidget);
    expect(find.text('Compteur caché pendant la récitation'), findsOneWidget);
    expect(find.byKey(const Key('recital-light')), findsOneWidget);
  });

  testWidgets('recital: someone outside can take a place', (tester) async {
    final repo = FakeWatchRepository()..recitalValue = _recital(seat: null, status: 'scheduled');
    await _pump(tester, const RecitalScreen(recitalId: 'rc1'), repo);
    expect(repo.calls, isEmpty); // not on air yet: their choice
    await tester.tap(find.byKey(const Key('recital-join')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('join'));
  });

  testWidgets('a live on air opens at once, without any profile, and closes back to the list', (tester) async {
    final repo = FakeWatchRepository()
      ..profileMissing = true
      ..recitalValue = _recital(seat: null)
      ..afterJoin = _recital();
    await _pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const RecitalScreen(recitalId: 'rc1'))),
            child: const Text('liste'),
          ),
        ),
        repo);
    await tester.tap(find.text('liste'));
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['join']);
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    expect(find.byKey(const Key('quick-profile-save')), findsNothing);
    await tester.tap(find.byKey(const Key('live-close')));
    await tester.pumpAndSettle();
    expect(find.text('liste'), findsOneWidget);
  });

  testWidgets('a full live: wait on the page, in as soon as there is a place', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(seat: null)
      ..afterJoin = _recital(seat: 'waiting');
    await _pump(tester, const RecitalScreen(recitalId: 'rc1'), repo);
    expect(find.byKey(const Key('live-stage')), findsNothing);
    repo.recitalValue = _recital();
    await tester.pump(RecitalController.pollEvery);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    expect(repo.calls, <String>['join']);
  });

  testWidgets('back after a long absence: a place is taken again by itself', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    repo
      ..recitalValue = _recital(seat: null)
      ..afterJoin = _recital();
    await tester.pump(RecitalController.pollEvery);
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['join']);
  });

  testWidgets('régie: the host allows a request and closes entries', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(host: true)
      ..speakersValue = <Speaker>[
        Speaker.fromJson(const <String, dynamic>{
          'id': 'sp1',
          'user_id': 'u9',
          'display_name': 'Fatou Démo',
          'region': 'Kaolack',
          'note': 'Ya-Sin',
          'for_minor': true,
          'camera_allowed': false,
          'status': 'pending',
        }),
      ];
    await _pump(tester, const RegieScreen(recitalId: 'rc1'), repo);
    expect(find.text('Fatou Démo'), findsOneWidget);
    expect(find.text('Fatou Démo veut rejoindre le live'), findsOneWidget); // at the top, at once
    expect(find.textContaining('micro seul'), findsWidgets);
    expect(find.byKey(const Key('regie-code')), findsOneWidget);
    await tester.tap(find.byKey(const Key('regie-accept-sp1')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('decide:sp1:accept'));
    await tester.ensureVisible(find.byKey(const Key('regie-entries')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('regie-entries')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('settings:{entries_closed: true}'));
  });

  testWidgets('create a recital with a number of places and an invitation code', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const CreateRecitalScreen(), repo);
    final submit = find.byKey(const Key('create-submit'));
    await tester.enterText(find.byKey(const Key('create-title')), 'Soirée démo');
    await tester.tap(find.byKey(const Key('create-cap-500')));
    await tester.ensureVisible(find.byKey(const Key('create-audience-invite')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-audience-invite')));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('create:')).single, 'create:Soirée démo:500:invite:request');
  });

  testWidgets('posting a child\'s recitation needs the parent\'s consent', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const PostClipScreen(), repo,
        extra: <Override>[videoPickerProvider.overrideWithValue(() async => _Bytes())]);
    await tester.tap(find.byKey(const Key('post-pick')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('post-title')), 'Al-Fatiha démo');
    await tester.ensureVisible(find.byKey(const Key('post-child')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('post-child')));
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('post-send'));
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    expect(tester.widget<ButtonStyleButton>(send).onPressed, isNull);
    await tester.tap(find.byKey(const Key('post-consent')));
    await tester.pumpAndSettle();
    expect(tester.widget<ButtonStyleButton>(send).onPressed, isNotNull);
  });

  testWidgets('a video filmed in the app is added to Talents, unless private', (tester) async {
    final repo = FakeWatchRepository();
    var filmed = 0;
    await _pump(tester, const PostClipScreen(), repo, extra: <Override>[
      videoCameraProvider.overrideWithValue(() async {
        filmed++;
        return _Bytes();
      }),
    ]);
    await tester.tap(find.byKey(const Key('post-film')));
    await tester.pumpAndSettle();
    expect(filmed, 1);
    expect(find.byKey(const Key('post-refilm')), findsOneWidget);
    final talents = find.byKey(const Key('post-talents'));
    expect(tester.widget<SwitchListTile>(talents).value, isTrue);
    await tester.enterText(find.byKey(const Key('post-title')), 'Mon talent');
    await tester.ensureVisible(find.byKey(const Key('post-private')));
    await tester.tap(find.byKey(const Key('post-private')));
    await tester.pumpAndSettle();
    expect(talents, findsNothing);
    await tester.tap(find.byKey(const Key('post-private')));
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('post-send'));
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('post:Mon talent:talents=true'));
  });

  testWidgets('a camera that cannot open says so', (tester) async {
    await _pump(tester, const PostClipScreen(), FakeWatchRepository(), extra: <Override>[
      videoCameraProvider.overrideWithValue(() async => throw Exception('denied')),
    ]);
    await tester.tap(find.byKey(const Key('post-film')));
    await tester.pump();
    expect(find.textContaining('La caméra n\'a pas pu'), findsOneWidget);
  });

  testWidgets('Talents page: people with their videos, in every language', (tester) async {
    for (final locale in const <Locale>[Locale('fr'), Locale('en'), Locale('wo'), Locale('ar')]) {
      final repo = FakeWatchRepository();
      await _pump(tester, const TalentStageScreen(), repo, locale: locale);
      expect(find.byKey(const Key('talent-u-a')), findsOneWidget);
      expect(find.text('Demba Démo'), findsOneWidget);
      expect(find.byKey(const Key('thumb-a')), findsOneWidget);
      expect(find.byKey(const Key('talent-film')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a filmed video is read piece by piece', (tester) async {
    await tester.runAsync(() async {
      final bytes = Uint8List.fromList(List<int>.generate(1000, (i) => i % 251));
      final src = XFileUploadSource(XFile.fromData(bytes), bytes.length);
      expect(await src.read(0, 400), bytes.sublist(0, 400));
      expect(await src.read(800, 400), bytes.sublist(800)); // the last piece is shorter
    });
  });

  testWidgets('feed renders in Wolof and Arabic', (tester) async {
    for (final locale in const <Locale>[Locale('wo'), Locale('ar')]) {
      final repo = FakeWatchRepository();
      await _pump(tester, const FeedScreen(), repo, locale: locale);
      expect(find.text(locale.languageCode == 'wo' ? 'Ngir yaw' : 'لك'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('verified verse text under a Hafs recitation, full passage in a sheet', (tester) async {
    final repo = FakeWatchRepository()..clips = <WatchClip>[_clip('a')];
    await _pump(tester, const FeedScreen(), repo);
    expect(find.textContaining('تَبَٰرَكَ'), findsOneWidget);
    expect(find.text('Béni soit (verset 1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('clip-verses')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('verses-sheet')), findsOneWidget);
    expect(find.text('5. Béni soit (verset 5)'), findsOneWidget);
  });

  testWidgets('no Hafs text under a Warsh recitation', (tester) async {
    final warsh = WatchClip.fromJson(<String, dynamic>{
      'id': 'w',
      'author_id': 'u',
      'author_name': 'Démo',
      'title': 'Warsh (démo)',
      'riwaya': 'warsh',
      'surah': 1,
      'ayah_from': 1,
      'ayah_to': 7,
      'status': 'published',
    });
    final repo = FakeWatchRepository()..clips = <WatchClip>[warsh];
    await _pump(tester, const FeedScreen(), repo);
    expect(find.textContaining('تَبَٰرَكَ'), findsNothing);
    expect(find.text('Texte Warsh bientôt'), findsOneWidget);
  });

  testWidgets('filters: young talents only', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const FeedScreen(), repo);
    await tester.tap(find.byKey(const Key('feed-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filter-young')));
    await tester.tap(find.byKey(const Key('filter-apply')));
    await tester.pumpAndSettle();
    expect(repo.lastFilter?.young, isTrue);
  });

  testWidgets('explore shows verified talents and team selections', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const ExploreScreen(), repo);
    expect(find.text('Talents vérifiés'), findsOneWidget);
    expect(find.text('Talents découverts (démo)'), findsOneWidget);
    expect(find.byKey(const Key('thumb-a')), findsOneWidget);
  });

  testWidgets('régie: the host broadcasts from the phone (simulation: preview only)', (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true);
    await _pump(tester, const RegieScreen(recitalId: 'rc1'), repo,
        extra: <Override>[whipPublisherProvider.overrideWithValue(pub)]);
    expect(find.byKey(const Key('broadcast-simulated')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('broadcast-camera')));
    await tester.tap(find.text('Son seul'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await tester.pumpAndSettle();
    expect(pub.calls, <String>['open:false', 'publish:null']);
    expect(repo.calls, isNot(contains('ingest'))); // simulated: no secret is fetched
    // the live opens in full screen
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-mute')));
    await tester.pumpAndSettle();
    // closing the full screen does not cut the live
    await tester.tap(find.byKey(const Key('live-close')));
    await tester.pumpAndSettle();
    expect(pub.calls, isNot(contains('stop')));
    await tester.ensureVisible(find.byKey(const Key('broadcast-stop')));
    await tester.tap(find.byKey(const Key('broadcast-stop')));
    await tester.pumpAndSettle();
    expect(pub.calls, containsAll(<String>['mute:true', 'stop']));
  });

  testWidgets('régie: a real phone broadcast fetches the WHIP address', (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    await _pump(tester, const RegieScreen(recitalId: 'rc1'), repo,
        extra: <Override>[whipPublisherProvider.overrideWithValue(pub)]);
    await tester.ensureVisible(find.byKey(const Key('broadcast-start')));
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await tester.pumpAndSettle();
    expect(pub.calls, <String>['open:true', 'publish:https://example.test/SECRET/webRTC/publish']);
  });

  testWidgets('régie: OBS settings with the key hidden, and the replay note', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(host: true, simulated: false, broadcast: 'encoder', keepReplay: true);
    await _pump(tester, const RegieScreen(recitalId: 'rc1'), repo);
    await tester.ensureVisible(find.byKey(const Key('broadcast-encoder')));
    await tester.tap(find.byKey(const Key('broadcast-encoder')));
    await tester.pumpAndSettle();
    expect(find.text('rtmps://example.test/live/'), findsOneWidget);
    expect(find.text('SECRETKEY'), findsNothing);
    expect(find.textContaining('vérifié par l\'équipe'), findsOneWidget);
  });

  testWidgets('recital sent from a phone plays with WebRTC', (tester) async {
    // The Lights constellation twinkles forever: ask for reduced motion so the screen settles.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final viewer = FakeViewer();
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(simulated: false)
      ..playbackValue = Playback.fromJson(const <String, dynamic>{
        'token': 't',
        'expires_at': '2030-01-01T00:00:00Z',
        'master_url': 'https://example.test/in1/webRTC/play',
        'webrtc_url': 'https://example.test/in1/webRTC/play',
        'renditions': <dynamic>[
          <String, dynamic>{
            'name': 'webrtc',
            'kind': 'webrtc',
            'kbps': 0,
            'url': 'https://example.test/in1/webRTC/play'
          },
        ],
        'simulated': false,
      });
    await _pump(tester, const RecitalScreen(recitalId: 'rc1'), repo,
        extra: <Override>[whepViewerProvider.overrideWithValue(viewer)]);
    expect(viewer.calls, <String>['play:https://example.test/in1/webRTC/play']);
    expect(find.byKey(const Key('live-stage')), findsOneWidget); // full screen, like TikTok
  });

  testWidgets('the host\'s live goes on after leaving the control room', (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    await _pump(tester, const _Leaving(), repo, extra: <Override>[whipPublisherProvider.overrideWithValue(pub)]);
    await tester.tap(find.text('régie'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('broadcast-start')));
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('broadcast-panel')), findsNothing);
    expect(pub.calls, isNot(contains('stop')));
  });

  testWidgets('live: each tap on the screen sends lights from under the finger, sent together', (tester) async {
    final repo = FakeWatchRepository()..recitalValue = _recital(extra: const <String, dynamic>{'sparkles': 10});
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    LiveLightsState lights() => tester.state<LiveLightsState>(find.byType(LiveLights));
    expect(find.byKey(const Key('live-light-hint')), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(Offset(300, 900 + i * 40));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(lights().showing, 9); // mine rise at once, even with quick taps
    expect(find.byKey(const Key('live-light-hint')), findsNothing); // understood
    await tester.pump(RecitalController.lightBatch);
    expect(repo.calls.where((c) => c.startsWith('light:')), <String>['light:3']); // one request for 3 taps
    await tester.pump(const Duration(seconds: 4)); // my lights fade away
    expect(lights().showing, 0);
    // others sent 5 more: they appear on my screen too (mine are not counted twice)
    repo.recitalValue = _recital(extra: const <String, dynamic>{'sparkles': 18});
    await ProviderScope.containerOf(tester.element(find.byKey(const Key('live-stage'))))
        .read(recitalControllerProvider('rc1').notifier)
        .refresh();
    await tester.pump(const Duration(milliseconds: 50));
    expect(lights().showing, 5);
    await tester.pump(const Duration(seconds: 4));
  });

  AudienceMember person(String id, String name, {bool online = true, bool mod = false, int minute = 0}) =>
      AudienceMember.fromJson(<String, dynamic>{
        'user_id': id,
        'display_name': name,
        'region': 'Dakar',
        'seat': 'seated',
        'is_moderator': mod,
        'joined_at': '2027-01-01T20:${minute.toString().padLeft(2, '0')}:00Z',
        'online': online,
      });

  RecitalController liveCtrl(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byKey(const Key('live-stage'))))
          .read(recitalControllerProvider('rc1').notifier);

  testWidgets('live: the host sees who joins, takes someone out, and lets them in again', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(host: true)
      ..audienceValue = <AudienceMember>[person('u1', 'Moussa'), person('u2', 'Fatou', online: false)];
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    expect(find.descendant(of: find.byKey(const Key('live-people')), matching: find.text('1')), findsOneWidget);
    expect(find.byKey(const Key('live-arrival')), findsNothing); // already there when the live opened

    repo.audienceValue = <AudienceMember>[...repo.audienceValue, person('u3', 'Khady', minute: 5)];
    await liveCtrl(tester).refresh();
    await tester.pump();
    expect(find.text('Khady a rejoint le live'), findsOneWidget);
    await tester.pump(LiveArrivals.showFor);
    expect(find.byKey(const Key('live-arrival')), findsNothing);

    await tester.tap(find.byKey(const Key('live-people')));
    await tester.pumpAndSettle();
    expect(find.text('2 personnes en ligne'), findsOneWidget);
    // online first, the latest at the top; then those who left the app
    final y = <String, double>{
      for (final id in <String>['u1', 'u2', 'u3']) id: tester.getTopLeft(find.byKey(Key('live-person-$id'))).dy
    };
    expect(y['u3']! < y['u1']! && y['u1']! < y['u2']!, isTrue);

    await tester.tap(find.byKey(const Key('live-take-out-u1')));
    await tester.pumpAndSettle();
    expect(repo.calls, isNot(contains('ban:u1'))); // asks first
    await tester.tap(find.byKey(const Key('take-out-confirm')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('ban:u1'));
    expect(find.byKey(const Key('live-person-u1')), findsNothing);
    await tester.tap(find.byKey(const Key('live-let-back-u1')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('unban:u1'));
    expect(find.byKey(const Key('live-out-u1')), findsNothing);
  });

  testWidgets('live: nothing pops up during a recitation, and viewers never see the list', (tester) async {
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, recitation: true);
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    repo.audienceValue = <AudienceMember>[person('u1', 'Moussa')];
    await liveCtrl(tester).refresh();
    await tester.pump();
    expect(find.byKey(const Key('live-arrival')), findsNothing);

    final viewer = FakeWatchRepository();
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), viewer);
    expect(find.byKey(const Key('live-people')), findsNothing);
    expect(find.byKey(const Key('live-end')), findsNothing);
  });

  testWidgets('live: a moderator does not take out another moderator', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(extra: const <String, dynamic>{'can_moderate': true})
      ..audienceValue = <AudienceMember>[person('u1', 'Moussa'), person('u2', 'Fatou', mod: true)];
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    expect(find.byKey(const Key('live-end')), findsNothing);
    await tester.tap(find.byKey(const Key('live-people')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live-take-out-u1')), findsOneWidget);
    expect(find.byKey(const Key('live-take-out-u2')), findsNothing);
  });

  testWidgets('live: the platform team can end the live of someone else', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(extra: const <String, dynamic>{'can_moderate': true, 'can_end': true});
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    await tester.tap(find.byKey(const Key('live-end')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-end-confirm')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('end'));
  });

  testWidgets('live: someone taken out hears nothing more, stops sending and is told', (tester) async {
    final pub = FakePublisher();
    final viewer = FakeViewer();
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(simulated: false, extra: const <String, dynamic>{'my_speak_status': 'on_stage'})
      ..playbackValue = Playback.fromJson(const <String, dynamic>{
        'token': 't',
        'expires_at': '2027-01-01T20:00:00Z',
        'webrtc_url': 'https://example.test/x/whep',
        'renditions': <dynamic>[],
      });
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo, extra: <Override>[
      whipPublisherProvider.overrideWithValue(pub),
      whepViewerProvider.overrideWithValue(viewer),
    ]);
    await tester.tap(find.byKey(const Key('live-camera')));
    await tester.pumpAndSettle();
    pub.calls.clear();
    viewer.calls.clear();
    repo.gone = true;
    await liveCtrl(tester).refresh();
    await tester.pumpAndSettle();
    expect(viewer.calls, contains('stop'));
    expect(pub.calls, contains('stop'));
    expect(find.text("L'hôte vous a fait sortir de ce live."), findsWidgets);
    await tester.pump(const Duration(seconds: 5));
    expect(viewer.calls.where((c) => c.startsWith('play')), isEmpty); // never tries again
  });

  testWidgets('live: comments in colour, the host marked', (tester) async {
    final repo = FakeWatchRepository()
      ..chatValue = ChatPage.fromJson(const <String, dynamic>{
        'paused': false,
        'slow_mode_s': 0,
        'messages': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'm1', 'display_name': 'Awa Démo', 'body': 'Bienvenue', 'is_host': true},
          <String, dynamic>{'id': 'm2', 'display_name': 'Ibou Démo', 'body': 'Salam', 'is_host': false},
        ],
      });
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    expect(find.text('Bienvenue'), findsOneWidget);
    expect(find.text('Hôte'), findsOneWidget);
    final name = tester.widget<Text>(find.text('Ibou Démo'));
    expect(name.style?.color, isNot(NafarBrand.gold));
  });

  testWidgets('live: someone watching asks to join, the host accepts from the live', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    await tester.tap(find.byKey(const Key('live-join')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-join-send')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('ask::false'));
    // waiting, in words; then the answer is no
    repo.recitalValue = _recital(extra: const <String, dynamic>{'my_speak_status': 'pending'});
    await liveCtrl(tester).refresh();
    await tester.pumpAndSettle();
    expect(find.text('Demande envoyée. Le modérateur va répondre.'), findsOneWidget);
    expect(find.byKey(const Key('live-join')), findsNothing);
    repo.recitalValue = _recital();
    await liveCtrl(tester).refresh();
    await tester.pump();
    expect(find.text("Le modérateur n'a pas accepté cette fois."), findsOneWidget);
  });

  testWidgets('live: the first time someone writes or asks to join, their name is asked on the spot', (tester) async {
    final repo = FakeWatchRepository()..profileMissing = true;
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    await tester.tap(find.byKey(const Key('live-join')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-join-send')));
    await tester.pumpAndSettle();
    expect(find.text("J'ai 18 ans ou plus, j'accepte les règles"), findsOneWidget);
    await tester.tap(find.byKey(const Key('quick-profile-save'))); // the name is already there
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['profile:Moussa:true', 'ask::false']); // and the request goes on by itself
    // closing the sheet sends nothing
    repo.profileMissing = true;
    await tester.enterText(find.byKey(const Key('live-chat-field')), 'Salam');
    await tester.tap(find.byKey(const Key('live-chat-send')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(450, 20));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('chat')), isEmpty);
    expect(find.text('Salam'), findsOneWidget); // what they wrote is kept
  });

  testWidgets('live: everyone sees how many people are there', (tester) async {
    final repo = FakeWatchRepository()..recitalValue = _recital(extra: const <String, dynamic>{'online': 27});
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    expect(find.descendant(of: find.byKey(const Key('live-online')), matching: find.text('27')), findsOneWidget);
  });

  testWidgets('live: the host who comes back starts again from the live itself', (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo,
        extra: <Override>[whipPublisherProvider.overrideWithValue(pub)]);
    await tester.tap(find.byKey(const Key('live-camera')));
    await tester.pumpAndSettle();
    expect(pub.calls,
        <String>['open:true', 'mute:true', 'publish:https://example.test/SECRET/webRTC/publish']);
    expect(repo.calls.last, 'media:mic=false:camera=true');
    expect(find.byKey(const Key('live-guest-leave')), findsNothing);
  });

  testWidgets('live: the host sees who asks to join and accepts', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(host: true)
      ..speakersValue = <Speaker>[
        Speaker.fromJson(const <String, dynamic>{
          'id': 'sp1',
          'user_id': 'u1',
          'display_name': 'Fatou Démo',
          'region': 'Thiès',
          'note': 'Al-Ikhlas',
          'for_minor': false,
          'camera_allowed': true,
          'status': 'pending',
          'muted': false,
        }),
      ];
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo);
    expect(find.text('Fatou Démo veut rejoindre le live'), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-join-yes'))); // one tap
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['decide:sp1:accept']);
    repo.calls.clear();
    await tester.tapAt(const Offset(300, 900));
    await tester.pump(RecitalController.lightBatch);
    expect(repo.calls, isEmpty); // the host does not light their own live
    await tester.tap(find.byKey(const Key('live-join-requests')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-join-accept-sp1')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('decide:sp1:accept'));
  });

  testWidgets('live: the host ends the live in two taps, for everyone', (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    await _pump(tester, const _Leaving(), repo, extra: <Override>[whipPublisherProvider.overrideWithValue(pub)]);
    await tester.tap(find.text('régie'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('broadcast-start')));
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-end')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-end-confirm')));
    await tester.pumpAndSettle();
    expect(pub.calls, contains('stop'));
    expect(repo.calls, contains('end'));
    expect(find.byKey(const Key('live-stage')), findsNothing);
    expect(find.text('Le live est terminé. Merci !'), findsOneWidget);
  });

  testWidgets('leaving the live while on air: a small floating picture, a tap brings the live back',
      (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    final nav = GlobalKey<NavigatorState>();
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        secureStoreProvider.overrideWithValue(InMemorySecureStore()),
        ...testOverrides(repo),
        whipPublisherProvider.overrideWithValue(pub),
      ],
      child: MaterialApp(
        navigatorKey: nav,
        builder: (context, child) => OnAirLayer(navigatorKey: nav, child: child!),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const _Leaving(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('on-air-bubble')), findsNothing);
    await tester.tap(find.text('régie'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('broadcast-start')));
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    expect(find.byKey(const Key('on-air-bubble')), findsNothing); // the live is on screen
    await tester.tap(find.byKey(const Key('live-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byKey(const Key('on-air-bubble')), findsOneWidget); // still live, it shows
    await tester.tap(find.byKey(const Key('on-air-bubble')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    expect(find.byKey(const Key('on-air-bubble')), findsNothing);
    expect(pub.calls, isNot(contains('stop')));
  });

  testWidgets('host: the arrow leads to Accueil, and the phone\'s back closes the live', (tester) async {
    final pub = FakePublisher();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final id = repo.recitalValue.id;
    final router = GoRouter(initialLocation: Routes.watchRegie(id), routes: <RouteBase>[
      GoRoute(path: Routes.home, builder: (_, __) => const Scaffold(body: Text('page accueil'))),
      GoRoute(path: Routes.live, builder: (_, __) => const Scaffold(body: Text('page live')), routes: <RouteBase>[
        GoRoute(
            path: 'r/:id',
            builder: (_, __) => const Scaffold(body: Text('page du live')),
            routes: <RouteBase>[GoRoute(path: 'regie', builder: (_, __) => RegieScreen(recitalId: id))]),
      ]),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        secureStoreProvider.overrideWithValue(InMemorySecureStore()),
        ...testOverrides(repo),
        whipPublisherProvider.overrideWithValue(pub),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => OnAirLayer(navigatorKey: router.routerDelegate.navigatorKey, child: child!),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400)); // the floating picture never stops pulsing
      }
    }

    await settle();
    await tester.ensureVisible(find.byKey(const Key('broadcast-start')));
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await settle();
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-close')));
    await settle();
    expect(find.text('page accueil'), findsOneWidget);
    expect(find.byKey(const Key('on-air-bubble')), findsOneWidget);

    // Opened again from the floating picture: "back" in the browser closes it.
    await tester.tap(find.byKey(const Key('on-air-bubble')));
    await settle();
    expect(find.byKey(const Key('live-stage')), findsOneWidget);
    await router.routeInformationProvider
        .didPushRouteInformation(RouteInformation(uri: Uri.parse(Routes.live)));
    await settle();
    expect(find.byKey(const Key('live-stage')), findsNothing);
    expect(find.text('page live'), findsOneWidget);
    expect(find.byKey(const Key('on-air-bubble')), findsOneWidget);

    // From the live to its control room, and home from there in one tap.
    await tester.tap(find.byKey(const Key('on-air-bubble')));
    await settle();
    await tester.tap(find.byKey(const Key('live-regie')));
    await settle();
    expect(find.byType(RegieScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('go-home')));
    await settle();
    expect(find.text('page accueil'), findsOneWidget);
    expect(pub.calls, isNot(contains('stop')));
  });

  testWidgets('a guest on stage sends camera and microphone, is muted by the host, leaves', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final pub = FakePublisher();
    final viewer = FakeViewer();
    Speaker me({bool muted = false}) => Speaker.fromJson(<String, dynamic>{
          'id': 'sp-me',
          'user_id': 'u-me',
          'display_name': 'Moi Démo',
          'for_minor': false,
          'camera_allowed': true,
          'status': 'on_stage',
          'muted': muted,
          'is_me': true,
          'whep_url': 'https://example.test/me/whep',
        });
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(simulated: false, extra: const <String, dynamic>{'my_speak_status': 'on_stage'})
      ..speakersValue = <Speaker>[me()];
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo, extra: <Override>[
      whipPublisherProvider.overrideWithValue(pub),
      whepViewerProvider.overrideWithValue(viewer),
    ]);
    expect(find.text('Vous'), findsOneWidget); // my own tile, no second player for me
    // Accepted: two plain buttons, everything off until they tap.
    expect(find.text('Vous êtes accepté ! Allumez votre micro ou votre caméra.'), findsOneWidget);
    expect(find.text('Allumer le micro'), findsOneWidget);
    expect(find.text('Allumer la caméra'), findsOneWidget);
    expect(find.byKey(const Key('live-flip')), findsNothing);
    expect(pub.calls, isEmpty);
    pub.audioOnly = true;
    await tester.tap(find.byKey(const Key('live-mute')));
    await tester.pumpAndSettle();
    expect(repo.calls, containsAllInOrder(<String>['guestIngest', 'media:mic=true:camera=false']));
    expect(pub.calls, <String>['open:false', 'publish:https://example.test/GUEST/whip']);
    expect(find.text('Éteindre le micro'), findsOneWidget);
    pub.calls.clear();
    // the camera while speaking: the live is sent anew once, with the picture
    await tester.tap(find.byKey(const Key('live-camera')));
    await tester.pumpAndSettle();
    expect(pub.calls, <String>['camera:front', 'publish:https://example.test/GUEST/whip']);
    expect(repo.calls.last, 'media:mic=true:camera=true');
    pub.calls.clear();
    // turn it round with the button, then by a double tap on my picture
    await tester.tap(find.byKey(const Key('live-flip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-my-tile')));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const Key('live-my-tile')));
    await tester.pumpAndSettle();
    expect(pub.calls, <String>['camera:back', 'camera:front']);
    // no back camera: the one that worked comes back, and it says so
    pub.noBackCamera = true;
    await tester.tap(find.byKey(const Key('live-flip')));
    await tester.pumpAndSettle();
    expect(pub.calls.sublist(2), <String>['camera:back', 'camera:front']);
    expect(find.text('Éteindre la caméra'), findsOneWidget);
    expect(find.textContaining('ne répond pas'), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-camera')));
    await tester.pumpAndSettle();
    expect(pub.calls.last, 'camera:off');
    expect(repo.calls.last, 'media:mic=true:camera=false');
    // the host turns my microphone off
    repo.speakersValue = <Speaker>[me(muted: true)];
    await ProviderScope.containerOf(tester.element(find.byKey(const Key('live-stage'))))
        .read(recitalControllerProvider('rc1').notifier)
        .refresh();
    await tester.pumpAndSettle();
    expect(pub.calls, contains('mute:true'));
    expect(find.text('L\'hôte a coupé votre micro.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-guest-leave')));
    await tester.pumpAndSettle();
    expect(pub.calls, contains('stop'));
    expect(repo.calls, contains('stopSpeaking'));
  });

  testWidgets('a child on stage sends sound only', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final pub = FakePublisher();
    final repo = FakeWatchRepository()
      ..guestIsChild = true
      ..recitalValue = _recital(simulated: false, extra: const <String, dynamic>{'my_speak_status': 'on_stage'})
      ..speakersValue = <Speaker>[
        Speaker.fromJson(const <String, dynamic>{
          'id': 'sp-kid',
          'user_id': 'u-me',
          'display_name': 'Enfant Démo',
          'for_minor': true,
          'camera_allowed': false,
          'status': 'on_stage',
          'is_me': true,
        }),
      ];
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo, extra: <Override>[
      whipPublisherProvider.overrideWithValue(pub),
      whepViewerProvider.overrideWithValue(FakeViewer()),
    ]);
    expect(find.byKey(const Key('live-camera')), findsNothing);
    await tester.tap(find.byKey(const Key('live-mute')));
    await tester.pumpAndSettle();
    expect(pub.calls, <String>['open:false', 'publish:https://example.test/GUEST/whip']);
  });

  testWidgets('everyone inside watches and hears each guest on stage', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final guest = FakeViewer();
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(simulated: false)
      ..speakersValue = <Speaker>[
        Speaker.fromJson(const <String, dynamic>{
          'id': 'sp2',
          'user_id': 'u2',
          'display_name': 'Ami Démo',
          'for_minor': false,
          'camera_allowed': true,
          'status': 'on_stage',
          'whep_url': 'https://example.test/guest2/whep',
        }),
      ];
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo, extra: <Override>[
      whepViewerProvider.overrideWithValue(FakeViewer()),
      guestViewerProvider.overrideWith((ref, id) => guest),
    ]);
    expect(find.text('Ami Démo'), findsOneWidget);
    expect(guest.calls.first, 'play:https://example.test/guest2/whep');
    expect(find.byKey(const Key('live-controls')), findsNothing); // not on stage
    await tester.enterText(find.byKey(const Key('live-chat-field')), 'Salam');
    await tester.tap(find.byKey(const Key('live-chat-send')));
    await tester.pumpAndSettle();
  });

  testWidgets('the host still sees and hears a guest from the control room, away from the live', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final guest = FakeViewer();
    final repo = FakeWatchRepository()..recitalValue = _recital(host: true, simulated: false);
    final nav = GlobalKey<NavigatorState>();
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        secureStoreProvider.overrideWithValue(InMemorySecureStore()),
        ...testOverrides(repo),
        whipPublisherProvider.overrideWithValue(FakePublisher()),
        guestViewerProvider.overrideWith((ref, id) => guest),
      ],
      child: MaterialApp(
        navigatorKey: nav,
        builder: (context, child) => OnAirLayer(navigatorKey: nav, child: child!),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('fr'),
        home: const _Leaving(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('régie'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('broadcast-start')));
    await tester.tap(find.byKey(const Key('broadcast-start')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live-close')));
    await tester.pumpAndSettle();
    expect(guest.calls, isEmpty);
    // The guest comes on stage while the host is in the control room.
    repo.speakersValue = <Speaker>[
      Speaker.fromJson(const <String, dynamic>{
        'id': 'sp2',
        'user_id': 'u2',
        'display_name': 'Ami Démo',
        'camera_allowed': true,
        'status': 'on_stage',
        'whep_url': 'https://example.test/guest2/whep',
      }),
    ];
    await tester.pump(RecitalController.pollEvery);
    await tester.pumpAndSettle();
    expect(guest.calls.first, 'play:https://example.test/guest2/whep');
    expect(find.byKey(const Key('live-sound-sp2')), findsOneWidget);
    expect(find.byKey(const Key('regie-tile-sp2')), findsOneWidget);
    // Leaving the control room too: still heard, by the same player.
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live-sound-sp2')), findsOneWidget);
    expect(guest.calls, isNot(contains('stop')));
  });

  testWidgets('live: the counter shows the lights received and mine at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(simulated: false, extra: const <String, dynamic>{'sparkles': 41});
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo,
        extra: <Override>[whepViewerProvider.overrideWithValue(FakeViewer())]);
    final count = find.byKey(const Key('live-light-count'));
    expect(find.descendant(of: count, matching: find.text('41')), findsOneWidget);
    await tester.tapAt(const Offset(300, 900));
    await tester.pump();
    expect(find.descendant(of: count, matching: find.text('42')), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('live: invited on stage while watching, the answer is over the picture', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(simulated: false, extra: const <String, dynamic>{'my_speak_status': 'invited'});
    await _pump(tester, const LiveStageScreen(recitalId: 'rc1'), repo,
        extra: <Override>[whepViewerProvider.overrideWithValue(FakeViewer())]);
    await tester.tap(find.byKey(const Key('live-stage-accept')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('accept:false'));
  });

  testWidgets('a network cut: the same camera is sent again; a stop ends the retries', (tester) async {
    final pub = CutPublisher()..failures = 1;
    final air = OnAirController(pub);
    addTearDown(air.dispose);
    await air.start('rc1', camera: true, address: () async => 'https://example.test/whip');
    pub.cuts.add(StateError('cut'));
    expect(air.state.reconnecting, isTrue);
    expect(air.state.sending, isTrue);
    await tester.pump(const Duration(seconds: 1)); // fails once
    await tester.pump(const Duration(seconds: 2)); // back
    expect(air.state.reconnecting, isFalse);
    expect(pub.calls, <String>['open:true', for (var i = 0; i < 3; i++) 'publish:https://example.test/whip']);
    pub.cuts.add(StateError('cut'));
    await air.stop();
    await tester.pump(const Duration(seconds: 5));
    expect(air.state.sending, isFalse);
    expect(pub.calls.last, 'stop');
  });

  testWidgets('an ended recital links to its published replay; replays are marked in the feed', (tester) async {
    final repo = FakeWatchRepository()..recitalValue = _recital(status: 'ended', replayClip: 'clip-r');
    await _pump(tester, const RecitalScreen(recitalId: 'rc1'), repo);
    expect(find.byKey(const Key('recital-replay')), findsOneWidget);

    final feedRepo = FakeWatchRepository()
      ..clips = <WatchClip>[
        WatchClip.fromJson(<String, dynamic>{
          'id': 'r1',
          'author_id': 'h1',
          'author_name': 'Awa Démo',
          'title': 'Veillée (démo)',
          'riwaya': 'hafs',
          'region': '',
          'status': 'published',
          'audio_only': true,
          'views': 0,
          'likes': 0,
          'comments': 0,
          'recital_id': 'rc1',
        }),
      ];
    await _pump(tester, const FeedScreen(), feedRepo);
    expect(find.text('Replay'), findsOneWidget);
  });

  testWidgets('create a recital sent from OBS with a replay', (tester) async {
    final repo = FakeWatchRepository();
    await _pump(tester, const CreateRecitalScreen(), repo);
    await tester.enterText(find.byKey(const Key('create-title')), 'Soirée démo');
    await tester.ensureVisible(find.byKey(const Key('create-broadcast-encoder')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-broadcast-encoder')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('create-replay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-replay')));
    final submit = find.byKey(const Key('create-submit'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('broadcast:encoder:true'));
  });

  testWidgets('régie: Surprise from another live, a strong moment, and the co-host', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(host: true, extra: <String, dynamic>{
        'broadcast': 'encoder',
        'keep_replay': true,
        'cohost_id': 'u7',
        'cohost_name': 'Ibou Démo',
        'cohost_accepted': true,
      })
      ..candidatesValue = <SurpriseCandidate>[
        SurpriseCandidate.fromJson(const <String, dynamic>{
          'user_id': 'u5',
          'display_name': 'Jeune talent (démo)',
          'region': 'Kaolack',
          'where': 'Salon des jeunes de Kaolack (démo)',
          'kind': 'room',
        }),
      ]
      ..highlightsValue = <Highlight>[
        Highlight.fromJson(const <String, dynamic>{
          'id': 'h1',
          'title': 'Al-Mulk 1 (démo)',
          'at_s': 75,
          'duration_s': 60,
          'state': 'marked'
        }),
      ];
    await _pump(tester, const RegieScreen(recitalId: 'rc1'), repo);
    expect(find.text('Ibou Démo co-anime avec vous'), findsOneWidget);
    expect(find.text('01:15 · Sera coupé du replay'), findsOneWidget);
    await tester.tap(find.byKey(const Key('regie-surprise')));
    await tester.pumpAndSettle();
    expect(find.text('Salon des jeunes de Kaolack (démo) · Kaolack'), findsOneWidget);
    await tester.tap(find.byKey(const Key('surprise-invite-u5')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('surprise:u5'));
    await tester.tap(find.byKey(const Key('regie-highlight')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('highlight-title')), 'Ya-Sin, la fin');
    await tester.tap(find.byKey(const Key('highlight-save')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('highlight:Ya-Sin, la fin'));
    await tester.tap(find.byKey(const Key('regie-cohost-remove')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('cohost-remove'));
  });

  testWidgets('a Surprise guest without a place sees the invitation and accepts for a child', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(seat: null, extra: <String, dynamic>{
        'my_speak_status': 'invited',
        'my_surprise_from': 'Salon des jeunes de Kaolack (démo)',
        'my_invite_note': 'Venez réciter Al-Mulk',
      });
    await _pump(tester, const RecitalScreen(recitalId: 'rc1'), repo);
    expect(find.byKey(const Key('recital-stage-invite')), findsOneWidget);
    expect(find.byKey(const Key('recital-join')), findsNothing);
    expect(find.textContaining('Surprise · depuis Salon des jeunes de Kaolack (démo)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('recital-accept-child')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('accept:true'));
  });

  testWidgets('co-host invitation on the recital', (tester) async {
    final repo = FakeWatchRepository()
      ..recitalValue = _recital(seat: null, extra: <String, dynamic>{'cohost_invited_me': true});
    await _pump(tester, const RecitalScreen(recitalId: 'rc1'), repo);
    await tester.tap(find.byKey(const Key('recital-cohost-accept')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('cohost-accept'));
  });

  testWidgets('invitations wait in the Live tab', (tester) async {
    final repo = FakeWatchRepository();
    repo.invitationsValue = <StageInvitation>[
      StageInvitation.fromJson(const <String, dynamic>{
        'kind': 'surprise',
        'recital_id': 'rc9',
        'recital_title': 'Nuit de Saint-Louis (démo)',
        'host_name': 'Awa Démo',
        'surprise_from': 'Salon de Kaolack (démo)',
      }),
    ];
    await _pump(tester, const LiveHubScreen(), repo);
    expect(find.byKey(const Key('invitation-surprise-rc9')), findsOneWidget);
    expect(find.text('Awa Démo vous invite sur scène'), findsOneWidget);
  });

  testWidgets('a highlight is badged in the feed, not as a replay', (tester) async {
    final repo = FakeWatchRepository()
      ..clips = <WatchClip>[
        WatchClip.fromJson(<String, dynamic>{..._clipJson('h'), 'recital_id': 'rc1', 'kind': 'highlight'}),
      ];
    await _pump(tester, const FeedScreen(), repo);
    expect(find.text('Moment fort'), findsOneWidget);
    expect(find.text('Replay'), findsNothing);
  });
}

/// A screen that opens the control room, to leave it again.
class _Leaving extends StatelessWidget {
  const _Leaving();
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const RegieScreen(recitalId: 'rc1'))),
            child: const Text('régie'),
          ),
        ),
      );
}
