import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/models/live.dart';
import 'package:nafar/core/widgets/simulated_badge.dart';
import 'package:nafar/features/auth/data/auth_repository.dart';
import 'package:nafar/features/live/data/live_player.dart';
import 'package:nafar/features/live/data/live_repository.dart';
import 'package:nafar/features/live/presentation/live_screen.dart';

import 'helpers.dart';

const _relay = <RelaySegment>[
  RelaySegment(
    id: 's1',
    position: 1,
    city: 'Dakar',
    country: 'SN',
    reciterName: 'Récitant fictif A',
    status: RelayStatus.onAir,
  ),
  RelaySegment(
    id: 's2',
    position: 2,
    city: 'Montréal',
    country: 'CA',
    reciterName: 'Récitant fictif B',
    status: RelayStatus.planned,
  ),
];

class FakeLiveRepository extends LiveRepository {
  FakeLiveRepository({this.sessionsList, this.signedIn = true}) : super(Dio());

  List<LiveSession>? sessionsList;
  bool signedIn;
  bool recitation = false;
  int lights = 1200;
  int? audience = 350;
  final heartbeats = <String>[];
  final renewals = <String?>[];
  int lightCalls = 0;
  Duration tokenLifetime = const Duration(hours: 3);
  int _issued = 0;

  LiveSession get _session => LiveSession(
        id: 'live-1',
        eventId: 'evt-1',
        title: 'Scène principale (démo)',
        status: LiveStatus.live,
        scheduledAt: DateTime(2027, 3, 1, 20),
        recitationActive: recitation,
        relay: _relay,
      );

  @override
  Future<List<LiveSession>> sessions({String? eventId}) async =>
      sessionsList ?? <LiveSession>[_session];

  @override
  Future<LiveSession> session(String id) async => _session;

  @override
  Future<LiveState> state(String id) async => LiveState(
        status: LiveStatus.live,
        recitationActive: recitation,
        onAir: _relay[0],
        next: _relay[1],
        lights: lights,
        audience: recitation ? null : audience,
      );

  @override
  Future<Playback> playback(String id, {String? renew}) async {
    renewals.add(renew);
    final token = _issued++ == 0 ? 'tok' : 'tok$_issued';
    return _playbackFor(token);
  }

  Playback _playbackFor(String token) => Playback(
        token: token,
        expiresAt: DateTime.now().add(tokenLifetime),
        renditions: const <Rendition>[
          Rendition(
              name: 'audio_48', kbps: 48, url: 'https://sim/audio_48.m3u8'),
          Rendition(
              name: 'audio_96', kbps: 96, url: 'https://sim/audio_96.m3u8'),
          Rendition(
              name: 'audio_160', kbps: 160, url: 'https://sim/audio_160.m3u8'),
        ],
        simulated: true,
      );

  @override
  Future<void> heartbeat(String id, String token) async =>
      heartbeats.add(token);

  @override
  Future<bool> light(String id) async {
    lightCalls++;
    if (!signedIn) {
      throw const ApiException(message: 'auth', statusCode: 401);
    }
    return true;
  }

  @override
  Future<bool> hasLit(String id) async {
    if (!signedIn) throw const ApiException(message: 'auth', statusCode: 401);
    return false;
  }
}

class FakeLivePlayer implements LivePlayer {
  final played = <String>[];
  bool stopped = false;
  final errorsController = StreamController<Object>.broadcast();

  @override
  Stream<Object> get errors => errorsController.stream;

  @override
  Future<void> play(String url) async => played.add(url);

  @override
  Future<void> stop() async => stopped = true;

  @override
  Future<void> dispose() async {}
}

Future<void> _pump(
  WidgetTester tester,
  FakeLiveRepository repo,
  FakeLivePlayer player, {
  bool simulated = true,
}) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(
    const LiveScreen(eventId: 'evt-1'),
    overrides: <Override>[
      liveRepositoryProvider.overrideWithValue(repo),
      livePlayerProvider.overrideWithValue(player),
      streamingSimulatedProvider.overrideWithValue(simulated),
    ],
  ));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

/// The controller polls every few seconds: unmount before the test ends.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('says so clearly when nothing is live, and that it is simulated',
      (tester) async {
    await _pump(
      tester,
      FakeLiveRepository(sessionsList: const <LiveSession>[]),
      FakeLivePlayer(),
    );
    expect(find.text('SIMULATION — streaming non connecté'), findsOneWidget);
    expect(find.byType(SimulatedBadge), findsOneWidget);
    expect(find.byKey(const Key('live-none')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('a real broadcast is never labelled as a simulation',
      (tester) async {
    await _pump(
      tester,
      FakeLiveRepository(sessionsList: const <LiveSession>[]),
      FakeLivePlayer(),
      simulated: false,
    );
    expect(find.text('SIMULATION — streaming non connecté'), findsNothing);
    expect(find.byType(SimulatedBadge), findsNothing);
    expect(find.byKey(const Key('live-none')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('plays audio only at 48 kb/s first, then the chosen quality',
      (tester) async {
    final repo = FakeLiveRepository();
    final player = FakeLivePlayer();
    await _pump(tester, repo, player);

    expect(find.text('En direct'), findsOneWidget);
    expect(find.text('Au micro : Dakar · Récitant fictif A'), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-play')));
    await tester.pump();
    await tester.pump();
    expect(player.played, <String>['https://sim/audio_48.m3u8']);
    expect(repo.heartbeats, <String>['tok']); // counted in the audience
    expect(find.text('Arrêter'), findsOneWidget);

    await tester.tap(find.byKey(const Key('live-quality-96')));
    await tester.pump();
    expect(player.played.last, 'https://sim/audio_96.m3u8');

    await tester.tap(find.byKey(const Key('live-play')));
    await tester.pump();
    expect(player.stopped, isTrue);
    await _unmount(tester);
  });

  testWidgets('outside recitation: rounded counts and the Relay program',
      (tester) async {
    await _pump(tester, FakeLiveRepository(), FakeLivePlayer());
    expect(find.text('1200 lumières allumées'), findsOneWidget);
    expect(find.text("Environ 350 personnes à l'écoute"), findsOneWidget);
    expect(find.text('Ensuite : Montréal'), findsOneWidget);
    expect(find.text('NAFAR Relay'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('during a recitation the interface steps back', (tester) async {
    final repo = FakeLiveRepository()..recitation = true;
    await _pump(tester, repo, FakeLivePlayer());
    expect(find.byKey(const Key('live-recitation')), findsOneWidget);
    expect(find.byKey(const Key('live-audience')), findsNothing);
    expect(find.byKey(const Key('live-lights')), findsNothing);
    expect(find.byKey(const Key('live-next')), findsNothing);
    expect(find.text('NAFAR Relay'), findsNothing);
    // What stays: the player, who is on the mic, the silent sky and the light.
    expect(find.byKey(const Key('live-play')), findsOneWidget);
    expect(find.byKey(const Key('live-on-air')), findsOneWidget);
    expect(find.byKey(const Key('live-constellation')), findsOneWidget);
    expect(find.byKey(const Key('live-light')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('one silent light per person; signed out, it asks to sign in',
      (tester) async {
    final repo = FakeLiveRepository();
    await _pump(tester, repo, FakeLivePlayer());
    await tester.tap(find.byKey(const Key('live-light')));
    await tester.pump();
    expect(find.text('Votre lumière brille dans la salle'), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-light')));
    await tester.pump();
    expect(repo.lightCalls, 1); // disabled once lit
    await _unmount(tester);

    final out = FakeLiveRepository(signedIn: false);
    await _pump(tester, out, FakeLivePlayer());
    await tester.tap(find.byKey(const Key('live-light')));
    await tester.pump();
    expect(
      find.text(
          'Connectez-vous pour allumer votre lumière (une par personne).'),
      findsOneWidget,
    );
    await _unmount(tester);
  });

  testWidgets('distraction-free: no comment input, no likes', (tester) async {
    await _pump(tester, FakeLiveRepository(), FakeLivePlayer());
    expect(find.byType(TextField), findsNothing);
    expect(find.byIcon(Icons.favorite), findsNothing);
    expect(find.byIcon(Icons.thumb_up), findsNothing);
    await _unmount(tester);
  });

  testWidgets('renews the token before it expires, as the same listener',
      (tester) async {
    final repo = FakeLiveRepository()
      ..tokenLifetime = const Duration(minutes: 5, seconds: 20);
    final player = FakeLivePlayer();
    await _pump(tester, repo, player);
    await tester.tap(find.byKey(const Key('live-play')));
    await tester.pump();
    await tester.pump();
    expect(repo.renewals, <String?>[null]);

    await tester.pump(const Duration(seconds: 21)); // 5 min ahead of expiry
    await tester.pump();
    expect(
        repo.renewals, <String?>[null, 'tok']); // renewal carries the old token
    expect(player.played.last, 'https://sim/audio_48.m3u8');
    await tester.tap(find.byKey(const Key('live-play'))); // stop
    await tester.pump();
    await _unmount(tester);
  });

  testWidgets('a playback failure resets the button and says so',
      (tester) async {
    final repo = FakeLiveRepository();
    final player = FakeLivePlayer();
    await _pump(tester, repo, player);
    await tester.tap(find.byKey(const Key('live-play')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Arrêter'), findsOneWidget);

    player.errorsController.add(Exception('network lost'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Écouter'), findsOneWidget);
    expect(find.byKey(const Key('live-audio-error')), findsOneWidget);
    await _unmount(tester);
  });
}
