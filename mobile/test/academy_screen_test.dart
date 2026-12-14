import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/academy.dart';
import 'package:nafar/features/academy/data/academy_repository.dart';
import 'package:nafar/features/academy/presentation/academy_screen.dart';
import 'package:nafar/features/academy/presentation/course_screen.dart';
import 'package:nafar/features/academy/presentation/enrollment_screen.dart';

import 'helpers.dart';

// Fictional demo data: references only, no Quranic text.
const _surahs = <Surah>[
  Surah(number: 1, nameAr: 'الفَاتِحة', nameTranslit: 'Al-Faatiha', ayahs: 7),
  Surah(number: 2, nameAr: 'البَقَرَة', nameTranslit: 'Al-Baqara', ayahs: 286),
];

const _course = Course(
  id: 'c1',
  teacherName: 'Oustaz Fictif',
  title: 'Juz Amma (démo)',
  description: '',
  riwaya: 'hafs',
  level: 'beginner',
  language: 'fr',
  mode: 'Daara fictive',
  seatsLeft: 3,
  steps: <CourseStep>[
    CourseStep(id: 's1', position: 0, surah: 1, ayahFrom: 1, ayahTo: 7),
    CourseStep(id: 's2', position: 1, surah: 2, ayahFrom: 1, ayahTo: 5),
  ],
);

class FakeAcademyRepository extends AcademyRepository {
  FakeAcademyRepository() : super(Dio());

  final learnersList = <Learner>[];
  final enrollmentsList = <Enrollment>[];
  final calls = <String>[];

  @override
  Future<List<Surah>> surahs(String riwaya) async => _surahs;

  @override
  Future<List<Course>> courses() async => <Course>[_course];

  @override
  Future<List<Learner>> learners() async => List.of(learnersList);

  @override
  Future<List<Enrollment>> enrollments() async => List.of(enrollmentsList);

  @override
  Future<Learner> createLearner({
    required bool isSelf,
    required String fullName,
    required DateTime birthDate,
  }) async {
    final l = Learner(
        id: 'l${learnersList.length}',
        isSelf: isSelf,
        fullName: fullName,
        isMinor: !isSelf);
    learnersList.add(l);
    calls.add('learner:$fullName:$isSelf');
    return l;
  }

  @override
  Future<Enrollment> enroll(String courseId, String learnerId,
      {bool consent = false}) async {
    calls.add('enroll:$courseId:$learnerId:$consent');
    final e = Enrollment(
      id: 'e${enrollmentsList.length}',
      course: _course,
      learner: learnersList.firstWhere((l) => l.id == learnerId),
      progress: const <StepProgress>[],
    );
    enrollmentsList.add(e);
    return e;
  }

  @override
  Future<void> setStepState(
      String enrollmentId, String stepId, String state) async {
    calls.add('state:$stepId:$state');
  }

  @override
  Future<void> review(String enrollmentId, String stepId, String result) async {
    calls.add('review:$stepId:$result');
  }
}

Future<void> _pump(
    WidgetTester tester, Widget screen, FakeAcademyRepository repo) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(
    screen,
    overrides: <Override>[academyRepositoryProvider.overrideWithValue(repo)],
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('catalogue and empty learning, no ranking anywhere',
      (tester) async {
    final repo = FakeAcademyRepository();
    await _pump(tester, const AcademyScreen(), repo);
    expect(find.byKey(const Key('academy-no-enrollment')), findsOneWidget);
    expect(find.byKey(const Key('academy-course-c1')), findsOneWidget);
    expect(find.text('Avec Oustaz Fictif'), findsOneWidget);
    expect(find.textContaining('Classement'), findsNothing);
  });

  testWidgets('a parent enrolls a child only after ticking the consent',
      (tester) async {
    final repo = FakeAcademyRepository();
    await _pump(tester, const CourseScreen(courseId: 'c1'), repo);
    expect(find.textContaining('Al-Faatiha'), findsOneWidget);
    expect(find.textContaining('sourate entière'), findsOneWidget);
    expect(find.textContaining('versets 1 à 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('academy-who-child')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('academy-name')), 'Awa');
    await tester.tap(find.byKey(const Key('academy-birth')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academy-consent-text')), findsOneWidget);
    final enroll = find.byKey(const Key('academy-enroll'));
    expect(tester.widget<FilledButton>(enroll).onPressed, isNull);
    await tester.tap(find.byKey(const Key('academy-consent')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(enroll).onPressed, isNotNull);
    await tester.tap(enroll);
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['learner:Awa:false', 'enroll:c1:l0:true']);
  });

  testWidgets('the learner says "I know it", reviews when due', (tester) async {
    final repo = FakeAcademyRepository()
      ..learnersList.add(const Learner(
          id: 'l0', isSelf: true, fullName: 'Moussa', isMinor: false))
      ..enrollmentsList.add(const Enrollment(
        id: 'e0',
        course: _course,
        learner: Learner(
            id: 'l0', isSelf: true, fullName: 'Moussa', isMinor: false),
        progress: <StepProgress>[
          StepProgress(
              stepId: 's1',
              state: MemoState.validated,
              teacherNote: 'Très bien',
              reviewDue: true),
          StepProgress(stepId: 's2', state: MemoState.learning),
        ],
      ));
    await _pump(tester, const EnrollmentScreen(enrollmentId: 'e0'), repo);
    expect(find.text('1 / 2 étapes validées'), findsOneWidget);
    expect(find.text("Mot de l'enseignant : Très bien"), findsOneWidget);
    // no button lets the learner validate a step
    expect(find.textContaining('Valider'), findsNothing);
    await tester.tap(find.byKey(const Key('academy-ready-s2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academy-review-good-s1')));
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['state:s2:ready', 'review:s1:good']);
  });

  testWidgets('Arabic layout is right-to-left', (tester) async {
    final repo = FakeAcademyRepository();
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(const AcademyScreen(),
        locale: const Locale('ar'),
        overrides: <Override>[
          academyRepositoryProvider.overrideWithValue(repo)
        ]));
    await tester.pumpAndSettle();
    expect(find.text('أكاديمية نفر'), findsOneWidget);
    final dir = Directionality.of(
        tester.element(find.byKey(const Key('academy-course-c1'))));
    expect(dir, TextDirection.rtl);
  });
}
