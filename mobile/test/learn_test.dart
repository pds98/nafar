import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/features/learn/application/learn_controllers.dart';
import 'package:nafar/features/learn/data/assistant_repository.dart';
import 'package:nafar/features/learn/data/learn_content.dart';
import 'package:nafar/features/learn/data/prayer_times.dart';
import 'package:nafar/features/learn/data/voice.dart';
import 'package:nafar/features/learn/data/waxtaan.dart';
import 'package:nafar/features/learn/presentation/assistant_screen.dart';
import 'package:nafar/features/learn/presentation/guide_3d_screen.dart';
import 'package:nafar/features/learn/data/qibla.dart';
import 'package:nafar/features/learn/application/guide_look.dart';
import 'package:nafar/features/learn/presentation/qibla_screen.dart';
import 'package:nafar/features/learn/presentation/learn_screen.dart';
import 'package:nafar/features/learn/presentation/learn_topic_screen.dart';
import 'package:nafar/features/learn/presentation/prayer_times_screen.dart';
import 'package:nafar/features/learn/presentation/waxtaan_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

class _FakeAssistant extends AssistantRepository {
  _FakeAssistant({this.answer, this.error}) : super(Dio());

  final AssistantAnswer? answer;
  final ApiException? error;
  final questions = <String>[];
  final contexts = <List<String>>[];

  @override
  Future<AssistantAnswer> ask(String question, String lang, {List<String> context = const <String>[]}) async {
    questions.add('$lang:$question');
    contexts.add(context);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (error != null) throw error!;
    return answer!;
  }
}

class _FakeVoice implements VoiceIO {
  final spoken = <String>[];

  @override
  Future<bool> listen(String lang, {required void Function(String) onText, required void Function() onDone}) async {
    onText('comment faire les ablutions');
    return true;
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> speak(String text, String lang) async => spoken.add('$lang:$text');

  @override
  Future<void> stopSpeaking() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('prayer times', () {
    String at(PrayerCity c, DateTime t) {
      final l = c.local(t);
      return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
    }

    test('Dakar, 20 December: close to published timetables', () {
      final dakar = prayerCityById('dakar');
      final d = prayerTimes(dakar, DateTime(2026, 12, 20));
      // Published Dakar times for that day are about 06:13, 13:08, 16:20, 18:45, 19:57.
      expect(at(dakar, d.times[Prayer.subh]!), '06:13');
      expect(at(dakar, d.times[Prayer.dhuhr]!), '13:09');
      expect(at(dakar, d.times[Prayer.maghrib]!), '18:46');
      final order = Prayer.values.map((p) => d.times[p]!).toList();
      for (var i = 1; i < order.length; i++) {
        expect(order[i].isAfter(order[i - 1]), isTrue);
      }
    });

    test('Paris in June still has a dawn and a night time (high latitude rule)', () {
      final paris = prayerCityById('paris');
      final d = prayerTimes(paris, DateTime(2026, 6, 21));
      expect(d.times.values.every((t) => t.year == 2026), isTrue);
      expect(d.times[Prayer.subh]!.isBefore(d.sunrise), isTrue);
    });

    test('daylight saving: Paris +1 in winter, +2 in summer; Montréal -5 / -4', () {
      final paris = prayerCityById('paris'), mtl = prayerCityById('montreal');
      expect(paris.offsetAt(DateTime.utc(2026, 12, 20)), 1);
      expect(paris.offsetAt(DateTime.utc(2026, 7, 1)), 2);
      expect(paris.offsetAt(DateTime.utc(2026, 3, 29, 0, 59)), 1);
      expect(paris.offsetAt(DateTime.utc(2026, 3, 29, 1)), 2);
      expect(mtl.offsetAt(DateTime.utc(2026, 12, 20)), -5);
      expect(mtl.offsetAt(DateTime.utc(2026, 7, 1)), -4);
      expect(mtl.offsetAt(DateTime.utc(2026, 3, 8, 7)), -4);
      expect(mtl.offsetAt(DateTime.utc(2026, 11, 1, 6)), -5);
    });

    test('next prayer', () {
      final s = prayerSchedule(prayerCityById('dakar'), DateTime.utc(2026, 12, 20, 15));
      expect(s.next, Prayer.asr);
      expect(s.untilNext!.inMinutes, inInclusiveRange(70, 90));
      expect(prayerSchedule(prayerCityById('dakar'), DateTime.utc(2026, 12, 20, 23)).next, isNull);
    });
  });

  group('content', () {
    test('every language has the same guides, steps and actions', () {
      final fr = learnTopics('fr');
      for (final lang in <String>['en', 'ar', 'wo']) {
        final other = learnTopics(lang);
        expect(other.map((t) => t.id), fr.map((t) => t.id), reason: lang);
        for (var i = 0; i < fr.length; i++) {
          expect(other[i].sections.length, fr[i].sections.length, reason: '$lang ${fr[i].id}');
          for (var j = 0; j < fr[i].sections.length; j++) {
            final a = fr[i].sections[j].steps, b = other[i].sections[j].steps;
            expect(b.length, a.length, reason: '$lang ${fr[i].id} section $j');
            expect(b.map((s) => s.action), a.map((s) => s.action), reason: '$lang ${fr[i].id} section $j');
            expect(b.map((s) => s.arabic), a.map((s) => s.arabic), reason: '$lang ${fr[i].id} section $j');
          }
        }
      }
      expect(fr.map((t) => t.id), LearnIds.guides);
    });

    test('offline assistant finds the right guide in every language', () {
      expect(matchLearnPlaces('Comment faire les ablutions ?').first, LearnIds.wudu);
      expect(matchLearnPlaces('How do I pray Maghrib?').first, LearnIds.salat);
      expect(matchLearnPlaces('Naka laa war a jàpp ?').first, LearnIds.wudu);
      expect(matchLearnPlaces('كيف أتوضأ للصلاة').contains(LearnIds.salat), isTrue);
      expect(matchLearnPlaces('Je veux faire la Omra à La Mecque').first, LearnIds.makkah);
      expect(matchLearnPlaces('waxtaan Serigne Sam Mbaye').first, LearnIds.waxtaan);
      expect(matchLearnPlaces('bonjour'), isEmpty);
    });

    test('guide search finds the passage that answers', () {
      GuidePassage best(String lang, String q) => searchGuides(lang, q).first;
      expect(best('fr', 'Combien de fois on lave les pieds ?').title, 'Les pieds');
      expect(best('fr', 'Qu\'est-ce qui annule les ablutions ?').title, contains('Ce qui annule'));
      expect(best('fr', 'C\'est combien la zakat ?').text, contains('2,5 %'));
      expect(searchGuides('fr', 'Je n\'ai pas d\'eau pour mes ablutions', limit: 2).any((p) => p.text.contains('tayammum')),
          isTrue);
      expect(best('en', 'How many times do I wash my feet?').title.toLowerCase(), contains('feet'));
      expect(searchGuides('fr', 'bonjour toi'), isEmpty);
      expect(searchGuides('fr', 'ablutions', limit: 2).length, 2);
    });

    test('Waxtaan opens public YouTube searches', () {
      expect(waxtaanSpeakers.first.url.toString(),
          'https://www.youtube.com/results?search_query=Serigne+Sam+Mbaye+waxtaan');
    });
  });

  group('screens', () {
    testWidgets('menu: next prayer, guides, talks and assistant', (tester) async {
      await tester.pumpWidget(testApp(const LearnScreen(), overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 20, 15)),
      ]));
      await tester.pump();
      expect(find.text("Apprendre l'islam"), findsWidgets);
      expect(find.textContaining('Prochaine prière : Asr'), findsOneWidget);
      await tester.scrollUntilVisible(find.text("Les 5 piliers de l'islam"), 200);
      expect(find.text("Les 5 piliers de l'islam"), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('learn-assistant')), 200);
      expect(find.text('Waxtaan'), findsOneWidget);
    });

    testWidgets('ablutions guide in Wolof, numbered steps and Bismillah', (tester) async {
      await tester.pumpWidget(testApp(const LearnTopicScreen(topicId: LearnIds.wudu), locale: const Locale('wo')));
      await tester.pump();
      expect(find.text('Jàpp (woudou)'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('1'), 200);
      expect(find.text('1'), findsOneWidget);
      expect(find.text(Formula.bismillah), findsOneWidget);
    });

    testWidgets('prayer guide offers Al-Fatiha in the reader, never its text', (tester) async {
      await tester.pumpWidget(testApp(const LearnTopicScreen(topicId: LearnIds.salat)));
      await tester.pump();
      await tester.scrollUntilVisible(find.byKey(const Key('learn-action-fatiha')), 200);
      expect(find.byKey(const Key('learn-action-fatiha')), findsOneWidget);
    });

    testWidgets('prayer times for Dakar, next one highlighted', (tester) async {
      await tester.pumpWidget(testApp(const PrayerTimesScreen(), overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 20, 15)),
      ]));
      await tester.pump();
      expect(find.text('Dakar'), findsWidgets);
      expect(find.byKey(const Key('prayer-asr')), findsOneWidget);
      expect(find.text('06:13'), findsOneWidget);
    });

    testWidgets('Waxtaan opens the speaker page', (tester) async {
      final opened = <Uri>[];
      await tester.pumpWidget(testApp(WaxtaanScreen(open: (u) async {
        opened.add(u);
        return true;
      })));
      await tester.tap(find.text('Oustaz Alioune Sall'));
      expect(opened.single.queryParameters['search_query'], 'Oustaz Alioune Sall');
    });

    testWidgets('assistant: server answer, read aloud, suggested guide', (tester) async {
      final voice = _FakeVoice();
      final repo = _FakeAssistant(
          answer: const AssistantAnswer(answer: 'On commence par l’intention.', open: <String>['wudu']));
      await tester.pumpWidget(testApp(const AssistantScreen(), overrides: [
        assistantRepositoryProvider.overrideWithValue(repo),
        voiceProvider.overrideWithValue(voice),
      ]));
      await tester.enterText(find.byKey(const Key('assistant-question')), 'Comment faire les ablutions ?');
      await tester.tap(find.byKey(const Key('assistant-ask')));
      await tester.pumpAndSettle();
      expect(repo.questions.single, 'fr:Comment faire les ablutions ?');
      // The best passages of the guides go with the question, for the server's model.
      expect(repo.contexts.single, isNotEmpty);
      expect(repo.contexts.single.first, startsWith('Les ablutions >'));
      expect(find.text('On commence par l’intention.'), findsOneWidget);
      expect(find.byKey(const Key('assistant-open-wudu')), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistant-speak')));
      await tester.pumpAndSettle();
      expect(voice.spoken.single, 'fr:On commence par l’intention.');
    });

    testWidgets('assistant: answer from the web, with its sources to open', (tester) async {
      final opened = <Uri>[];
      final repo = _FakeAssistant(
          answer: const AssistantAnswer(
              answer: 'La Kaaba a été construite par Abraham et son fils Ismaël.',
              open: <String>[],
              sources: <AssistantSource>[AssistantSource(title: 'Kaaba — Wikipédia', url: 'https://fr.wikipedia.org/wiki/Kaaba')]));
      await tester.pumpWidget(testApp(AssistantScreen(open: (u) async {
        opened.add(u);
        return true;
      }), overrides: [
        assistantRepositoryProvider.overrideWithValue(repo),
        voiceProvider.overrideWithValue(_FakeVoice()),
      ]));
      await tester.enterText(find.byKey(const Key('assistant-question')), 'Qui a construit la Kaaba ?');
      await tester.tap(find.byKey(const Key('assistant-ask')));
      await tester.pump();
      expect(find.byKey(const Key('assistant-searching')), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Pages lues sur le net'), findsOneWidget);
      expect(find.text('fr.wikipedia.org'), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistant-source-0')));
      expect(opened.single.toString(), 'https://fr.wikipedia.org/wiki/Kaaba');
    });

    testWidgets('assistant offline: answers from the guides', (tester) async {
      final repo = _FakeAssistant(error: const ApiException(message: 'offline', code: 'assistant_offline'));
      await tester.pumpWidget(testApp(const AssistantScreen(), overrides: [
        assistantRepositoryProvider.overrideWithValue(repo),
        voiceProvider.overrideWithValue(_FakeVoice()),
      ]));
      await tester.tap(find.byKey(const Key('assistant-mic')));
      await tester.pump();
      expect(find.text('comment faire les ablutions'), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistant-mic'))); // stop: asks
      await tester.pumpAndSettle();
      // A real answer, in the guide's own words, and the guide to open.
      expect(find.byKey(const Key('assistant-guide-answer')), findsOneWidget);
      expect(find.textContaining('D\'après le guide « Les ablutions »'), findsOneWidget);
      expect(find.byKey(const Key('assistant-offline')), findsNothing);
      await tester.scrollUntilVisible(find.byKey(const Key('assistant-open-wudu')), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const Key('assistant-open-wudu')), findsOneWidget);
    });

    testWidgets('assistant offline, nothing in the guides: says so', (tester) async {
      final repo = _FakeAssistant(error: const ApiException(message: 'offline', code: 'assistant_offline'));
      await tester.pumpWidget(testApp(const AssistantScreen(), overrides: [
        assistantRepositoryProvider.overrideWithValue(repo),
        voiceProvider.overrideWithValue(_FakeVoice()),
      ]));
      await tester.enterText(find.byKey(const Key('assistant-question')), 'Bonjour toi');
      await tester.tap(find.byKey(const Key('assistant-ask')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistant-guide-answer')), findsNothing);
      expect(find.byKey(const Key('assistant-offline')), findsOneWidget);
    });
  });
  group('3D guide', () {
    test('one picture per step for ablutions and prayer, in every language', () {
      for (final lang in <String>['fr', 'en', 'ar', 'wo']) {
        expect(guide3dSteps(learnTopic(lang, LearnIds.wudu)!).length, 9, reason: lang);
        expect(guide3dSteps(learnTopic(lang, LearnIds.salat)!).length, 9, reason: lang);
      }
      expect(hasGuide3d(LearnIds.pillars), isFalse);
    });

    test('taslim shows the head turned right, then left; tashahhud links to what to say', () {
      for (final lang in <String>['fr', 'en', 'ar', 'wo']) {
        final steps = guide3dSteps(learnTopic(lang, LearnIds.salat)!);
        expect(steps.last.$2.map((f) => f.side), <BodySide>[BodySide.headRight, BodySide.headLeft], reason: lang);
        expect(steps[steps.length - 2].$1.action, LearnAction.duas, reason: lang);
        final duas = learnTopic(lang, LearnIds.duas)!;
        expect(duas.sections.first.steps.first.arabic, Formula.tashahhud, reason: lang);
      }
    });

    testWidgets('ablutions guide offers the 3D view', (tester) async {
      await tester.pumpWidget(testApp(const LearnTopicScreen(topicId: LearnIds.wudu)));
      await tester.pump();
      expect(find.byKey(const Key('learn-open-3d')), findsOneWidget);
      expect(find.text('Voir en 3D, étape par étape'), findsOneWidget);
    });

    testWidgets('3D prayer guide pages through every step', (tester) async {
      await tester.pumpWidget(testApp(const Guide3dScreen(topicId: LearnIds.salat)));
      await tester.pump();
      expect(find.text('Étape 1 sur 9'), findsOneWidget);
      expect(find.byKey(const Key('guide3d-image-1-0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide3d-next')));
      await tester.pumpAndSettle();
      expect(find.text('Étape 2 sur 9'), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide3d-prev')));
      await tester.pumpAndSettle();
      expect(find.text('Étape 1 sur 9'), findsOneWidget);
      for (var i = 0; i < 8; i++) {
        await tester.tap(find.byKey(const Key('guide3d-next')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Étape 9 sur 9'), findsOneWidget);
      expect(find.text('Terminer'), findsOneWidget);
    });

    testWidgets('3D guide autoplay moves on by itself', (tester) async {
      await tester.pumpWidget(testApp(const Guide3dScreen(topicId: LearnIds.wudu), locale: const Locale('wo')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('guide3d-auto')));
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('guide3d-image-2-0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide3d-auto')));
      await tester.pump();
    });
  
    test('ablution pictures: precise parts, both sides in order, every file present', () {
      final steps = guide3dSteps(learnTopic('fr', LearnIds.wudu)!);
      expect(steps.length, 9);
      List<BodySide?> sides(int i) => <BodySide?>[for (final f in steps[i].$2) f.side];
      expect(sides(1), <BodySide>[BodySide.rightHand, BodySide.leftHand]);
      expect(sides(3), <BodySide>[BodySide.rightHand, BodySide.leftHand]);
      expect(sides(5), <BodySide>[BodySide.rightArm, BodySide.leftArm]);
      expect(sides(8), <BodySide>[BodySide.rightFoot, BodySide.leftFoot]);
      for (final (_, frames) in steps.skip(1)) {
        for (final f in frames) {
          expect(f.arrows, isNotEmpty, reason: f.image);
          for (final a in f.arrows) {
            for (final p in a.points) {
              expect(p.dx >= 0 && p.dx <= 1 && p.dy >= 0 && p.dy <= 1, isTrue, reason: f.image);
            }
          }
        }
      }
      for (final id in <String>[LearnIds.wudu, LearnIds.salat]) {
        for (final (_, frames) in guide3dSteps(learnTopic('fr', id)!)) {
          for (final f in frames) {
            for (final dir in _lookDirs) {
              expect(File(guide3dAsset(f.image, dir)).existsSync(), isTrue, reason: '$dir${f.image}');
            }
          }
        }
      }
    });

    testWidgets('arms: right arm first, then the left, with the side marker', (tester) async {
      await tester.pumpWidget(testApp(const Guide3dScreen(topicId: LearnIds.wudu)));
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.byKey(const Key('guide3d-next')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Étape 6 sur 9'), findsOneWidget);
      expect(find.byKey(const Key('guide3d-image-6-0')), findsOneWidget);
      expect(find.text('Bras droit'), findsNWidgets(2));
      await tester.tap(find.byKey(const Key('guide3d-side-6-1')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('guide3d-image-6-1')), findsOneWidget);
      expect(find.text('Bras gauche'), findsNWidgets(2));
    });
  });

  group('Figure look', () {
    test('folders per skin tone, kept as text', () {
      expect(const GuideLook().dir, '');
      expect(const GuideLook(tone: SkinTone.dark).dir, 'dark/');
      expect(const GuideLook(gender: FigureGender.woman, tone: SkinTone.light).dir, 'woman/light/');
      expect(GuideLook.parse('man.light'), const GuideLook(tone: SkinTone.light));
      expect(GuideLook.parse('garbage'), const GuideLook());
      for (final dir in _lookDirs) {
        for (var i = 0; i < qiblaFrames; i++) {
          expect(File(qiblaFrameAsset(i, dir)).existsSync(), isTrue, reason: '$dir$i');
        }
      }
    });

    testWidgets('choosing a darker skin tone, then a woman, changes the pictures', (tester) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(testApp(const Guide3dScreen(topicId: LearnIds.salat)));
      await tester.pump();
      bool shows(String path) => find
          .byWidgetPredicate((w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName == path)
          .evaluate()
          .isNotEmpty;
      expect(shows('assets/images/learn/3d/s1.webp'), isTrue);
      await tester.tap(find.byKey(const Key('guide-look')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Ton personnage'), findsOneWidget);
      await tester.tap(find.byKey(const Key('look-tone-dark')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(shows('assets/images/learn/3d/dark/s1.webp'), isTrue);
      await tester.tap(find.byKey(const Key('look-woman')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(shows('assets/images/learn/3d/woman/dark/s1.webp'), isTrue);
    });
  });

  group('Qibla', () {
    test('direction and distance from known cities', () {
      expect(qiblaBearing(14.6928, -17.4467), closeTo(73.9, 0.2));
      expect(qiblaBearing(45.5019, -73.5674), closeTo(58.7, 0.2));
      expect(qiblaBearing(48.8566, 2.3522), closeTo(119.2, 0.2));
      expect(kaabaDistanceKm(14.6928, -17.4467), closeTo(6070, 20));
    });

    test('the figure turns to face Mecca', () {
      expect(qiblaFrameFor(0).$1, 18); // straight ahead: seen from behind
      expect(qiblaFrameFor(90).$1, 9); // to the right: faces right
      expect(qiblaFrameFor(180).$1, 0); // behind you: faces you
      expect(qiblaFrameFor(-90).$1, 27);
      expect(qiblaFrameFor(5).$3, closeTo(0.5, 1e-9));
      expect(smoothAngle(359, 1, 0.5), closeTo(0, 1e-9));
      expect(norm180(350), -10);
    });

    testWidgets('compass: turn right, then facing the Qibla', (tester) async {
      final sensors = _FakeSensors();
      await tester.pumpWidget(testApp(const QiblaScreen(), overrides: [
        phoneSensorsProvider.overrideWithValue(sensors),
      ]));
      sensors.heading.add(0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Tourne-toi vers la droite (74°)'), findsOneWidget);
      expect(find.byKey(const Key('qibla-frame-10')), findsOneWidget);
      expect(find.byKey(const Key('qibla-glow')), findsNothing);
      for (var i = 0; i < 30; i++) {
        sensors.heading.add(74);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Tu es face à la Qibla'), findsOneWidget);
      expect(find.byKey(const Key('qibla-frame-18')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('qibla-glow')), findsOneWidget); // the figure lights up
      for (var i = 0; i < 20; i++) {
        sensors.heading.add(0);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const Key('qibla-glow')), findsNothing); // and goes out when you turn away
      expect(find.textContaining('Depuis Dakar'), findsOneWidget);
      await sensors.close();
    });

    testWidgets('a compass that shows magnetic north is corrected for the place', (tester) async {
      await _tall(tester);
      final sensors = _FakeSensors()
        ..here = (lat: 45.5019, lng: -73.5674) // Montreal: magnetic north is about 14 degrees west
        ..magneticNorth = true;
      await tester.pumpWidget(testApp(const QiblaScreen(), overrides: [
        phoneSensorsProvider.overrideWithValue(sensors),
      ]));
      await tester.pump(const Duration(milliseconds: 100));
      final bearing = qiblaBearing(45.5019, -73.5674);
      sensors.heading.add(norm360(bearing + 13.6)); // what the magnet shows when facing the Kaaba
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Tu es face à la Qibla'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await sensors.close();
    });

    testWidgets('automatic: the phone position is used, and one tap turns on an iPhone compass', (tester) async {
      final sensors = _FakeSensors()
        ..here = (lat: 48.8566, lng: 2.3522) // Paris
        ..tapFirst = true;
      await tester.pumpWidget(testApp(const QiblaScreen(), overrides: [
        phoneSensorsProvider.overrideWithValue(sensors),
      ]));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('qibla-bearing')), findsOneWidget);
      expect(find.textContaining('119'), findsWidgets);
      expect(find.text('Depuis ta position'), findsOneWidget);
      expect(find.byKey(const Key('qibla-enable')), findsOneWidget);
      await tester.tap(find.byKey(const Key('qibla-enable')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('qibla-enable')), findsNothing);
      for (var i = 0; i < 30; i++) {
        sensors.heading.add(119);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Tu es face à la Qibla'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await sensors.close();
    });

    testWidgets('no compass: turn the figure by hand', (tester) async {
      final sensors = _FakeSensors();
      await tester.pumpWidget(testApp(const QiblaScreen(), overrides: [
        phoneSensorsProvider.overrideWithValue(sensors),
      ]));
      sensors.heading.add(null);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('qibla-manual')), findsOneWidget);
      await tester.drag(find.byKey(const Key('qibla-stage')), const Offset(-120, 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Tu es face à la Qibla'), findsOneWidget);
      await sensors.close();
    });
  });
}

const _lookDirs = <String>['', 'light/', 'dark/', 'woman/', 'woman/light/', 'woman/dark/'];

class _FakeSensors implements PhoneSensors {
  final heading = StreamController<double?>.broadcast();
  final tilts = StreamController<(double, double)>.broadcast();

  @override
  Stream<double?> headings() => heading.stream;

  @override
  Stream<(double, double)> tilt() => tilts.stream;

  ({double lat, double lng})? here;
  bool tapFirst = false;

  @override
  bool magneticNorth = false;

  @override
  Future<({double lat, double lng})?> position() async => here;

  @override
  bool get needsCompassTap => tapFirst;

  @override
  Future<bool> requestCompass() async => true;

  Future<void> close() async {
    await heading.close();
    await tilts.close();
  }
}
