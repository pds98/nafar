import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/connect.dart';
import 'package:nafar/core/models/live.dart';
import 'package:nafar/features/connect/data/connect_repository.dart';
import 'package:nafar/features/connect/presentation/connect_screen.dart';
import 'package:nafar/features/connect/presentation/room_live_screen.dart';
import 'package:nafar/features/connect/presentation/room_screen.dart';
import 'package:nafar/features/live/data/live_player.dart';

import 'helpers.dart';

// Fictional demo data.
const _family = Room(
  id: 'r1',
  kind: RoomKind.family,
  name: 'Famille Fictive',
  isPrivate: true,
  memberCount: 3,
  myRole: MemberRole.owner,
  inviteCode: 'ABCDEFGH23',
);

const _public = Room(
  id: 'r2',
  kind: RoomKind.regional,
  name: 'Dakar (démo)',
  region: 'Dakar',
  language: 'wo',
  memberCount: 120,
);

class FakeConnectRepository extends ConnectRepository {
  FakeConnectRepository({this.member = true}) : super(Dio());

  bool member;
  final calls = <String>[];
  RoomLive current = RoomLive(
    id: 'l1',
    roomId: 'r1',
    roomName: 'Famille Fictive',
    hostName: 'Awa',
    title: 'Veillée (démo)',
    scheduledAt: DateTime(2027, 1, 1, 20),
    status: RoomLiveStatus.live,
    viewers: 4,
    likes: 2,
    lights: 1,
  );

  @override
  Future<ConnectProfile?> profile() async => member
      ? const ConnectProfile(displayName: 'Awa', region: 'Dakar', banned: false)
      : null;

  @override
  Future<ConnectProfile> join(
      {required String displayName,
      required String region,
      required bool adult}) async {
    calls.add('join:$displayName:$adult');
    member = true;
    return ConnectProfile(
        displayName: displayName, region: region, banned: false);
  }

  @override
  Future<List<Room>> myRooms() async => <Room>[_family];

  @override
  Future<List<Room>> discover() async => <Room>[_public];

  @override
  Future<List<RoomLive>> livesFeed() async => <RoomLive>[current];

  @override
  Future<Room> room(String id) async => id == 'r1' ? _family : _public;

  @override
  Future<List<Post>> posts(String roomId) async => <Post>[
        Post(
            id: 'p1',
            authorName: 'Moussa',
            body: 'Salam à tous',
            createdAt: DateTime(2026, 12, 14, 10),
            likes: 3),
      ];

  @override
  Future<List<RoomLive>> roomLives(String roomId) async => <RoomLive>[current];

  @override
  Future<void> writePost(String roomId, String body) async =>
      calls.add('post:$body');

  @override
  Future<void> likePost(String postId, {required bool like}) async =>
      calls.add('like:$postId:$like');

  @override
  Future<void> report(
          String targetType, String targetId, String reason) async =>
      calls.add('report:$targetType:$targetId:$reason');

  @override
  Future<RoomLive> planLive(String roomId,
      {required String title,
      required DateTime at,
      bool featuresMinor = false}) async {
    calls.add('plan:$title:$featuresMinor');
    return current;
  }

  @override
  Future<RoomLive> live(String id) async => current;

  @override
  Future<Playback> playback(String id, {String? renew}) async => Playback(
        token: 't',
        expiresAt: DateTime.now().add(const Duration(minutes: 30)),
        renditions: const <Rendition>[
          Rendition(name: 'audio_48', kbps: 48, url: 'u48'),
        ],
        simulated: true,
      );

  @override
  Future<void> heartbeat(String id, String token) async {}

  @override
  Future<void> light(String id) async => calls.add('light');

  @override
  Future<void> likeLive(String id, {required bool like}) async =>
      calls.add('likeLive:$like');
}

class FakePlayer implements LivePlayer {
  final played = <String>[];
  final _errors = StreamController<Object>.broadcast();

  @override
  Stream<Object> get errors => _errors.stream;

  @override
  Future<void> play(String url) async => played.add(url);

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

Future<void> _pump(
    WidgetTester tester, Widget screen, FakeConnectRepository repo,
    {Locale locale = const Locale('fr'), FakePlayer? player}) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(
    screen,
    locale: locale,
    overrides: <Override>[
      connectRepositoryProvider.overrideWithValue(repo),
      livePlayerProvider.overrideWithValue(player ?? FakePlayer()),
    ],
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('joining needs a name and the 18+ declaration', (tester) async {
    final repo = FakeConnectRepository(member: false);
    await _pump(tester, const ConnectScreen(), repo);
    expect(find.byKey(const Key('connect-rules')), findsOneWidget);
    final join = find.byKey(const Key('connect-join'));
    await tester.enterText(find.byKey(const Key('connect-name')), 'Awa');
    await tester.pump();
    expect(tester.widget<FilledButton>(join).onPressed, isNull);
    await tester.tap(find.byKey(const Key('connect-adult')));
    await tester.pump();
    await tester.tap(join);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(repo.calls, <String>['join:Awa:true']);
    expect(find.byKey(const Key('connect-room-r1')), findsOneWidget);
  });

  testWidgets('home lists lives, my rooms and public rooms', (tester) async {
    final repo = FakeConnectRepository();
    await _pump(tester, const ConnectScreen(), repo);
    expect(find.byKey(const Key('connect-live-l1')), findsOneWidget);
    expect(find.byKey(const Key('connect-room-r1')), findsOneWidget);
    expect(find.byKey(const Key('connect-room-r2')), findsOneWidget);
    expect(find.text('Communauté'), findsWidgets);
    expect(find.textContaining('Classement'), findsNothing);
  });

  testWidgets('room: invite code, post, like and report', (tester) async {
    final repo = FakeConnectRepository();
    await _pump(tester, const RoomScreen(roomId: 'r1'), repo);
    expect(find.text('Code à partager : ABCDEFGH23'), findsOneWidget);
    expect(find.text('Salam à tous'), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('connect-post-field')), 'Bonjour');
    await tester.pump();
    await tester.tap(find.byKey(const Key('connect-post-send')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('connect-like-p1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('connect-post-menu-p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Signaler'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('connect-reason-spam')));
    await tester.pumpAndSettle();
    expect(repo.calls,
        <String>['post:Bonjour', 'like:p1:true', 'report:post:p1:spam']);
  });

  testWidgets('a child in a live needs the parent consent', (tester) async {
    final repo = FakeConnectRepository();
    await _pump(tester, const RoomScreen(roomId: 'r1'), repo);
    await tester.tap(find.byKey(const Key('connect-plan-live')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('connect-live-title')), 'Mon fils récite');
    await tester.tap(find.byKey(const Key('connect-child')));
    await tester.pumpAndSettle();
    final plan = find.byKey(const Key('connect-live-plan'));
    expect(tester.widget<FilledButton>(plan).onPressed, isNull);
    await tester.tap(find.byKey(const Key('connect-child-consent')));
    await tester.pumpAndSettle();
    await tester.tap(plan);
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['plan:Mon fils récite:true']);
  });

  testWidgets('outside recitation: viewers and likes', (tester) async {
    final repo = FakeConnectRepository();
    final player = FakePlayer();
    await _pump(tester, const RoomLiveScreen(liveId: 'l1'), repo,
        player: player);
    expect(find.text('4 personnes écoutent'), findsOneWidget);
    expect(find.text("2 J'aime"), findsOneWidget);
    await tester.tap(find.byKey(const Key('connect-listen')));
    await tester.pump();
    expect(player.played, <String>['u48']);
    await tester.tap(find.byKey(const Key('connect-live-like')));
    await tester.pump();
    expect(repo.calls, contains('likeLive:true'));
  });

  testWidgets('during a recitation: no counter, no like, only the Light',
      (tester) async {
    final repo = FakeConnectRepository()
      ..current = RoomLive(
        id: 'l1',
        roomId: 'r1',
        roomName: 'Famille Fictive',
        hostName: 'Awa',
        title: 'Veillée (démo)',
        scheduledAt: DateTime(2027, 1, 1, 20),
        status: RoomLiveStatus.live,
        recitationActive: true,
        lights: 5,
      );
    await _pump(tester, const RoomLiveScreen(liveId: 'l1'), repo);
    expect(find.byKey(const Key('connect-recitation')), findsOneWidget);
    expect(find.byKey(const Key('connect-viewers')), findsNothing);
    expect(find.byKey(const Key('connect-live-like')), findsNothing);
    await tester.tap(find.byKey(const Key('connect-light')));
    await tester.pump();
    expect(repo.calls, <String>['light']);
  });

  testWidgets('Arabic layout is right-to-left', (tester) async {
    final repo = FakeConnectRepository();
    await _pump(tester, const ConnectScreen(), repo,
        locale: const Locale('ar'));
    expect(find.text('المجتمع'), findsWidgets);
    final dir = Directionality.of(
        tester.element(find.byKey(const Key('connect-room-r1'))));
    expect(dir, TextDirection.rtl);
  });

  testWidgets('Wolof strings are used', (tester) async {
    final repo = FakeConnectRepository();
    await _pump(tester, const ConnectScreen(), repo,
        locale: const Locale('wo'));
    expect(find.text('Samay ndaje'), findsOneWidget);
  });
}
