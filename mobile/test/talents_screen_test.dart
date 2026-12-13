import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/talent.dart';
import 'package:nafar/features/talents/data/audio_picker.dart';
import 'package:nafar/features/talents/data/talents_repository.dart';
import 'package:nafar/features/talents/data/tus_uploader.dart';
import 'package:nafar/features/talents/presentation/apply_talent_screen.dart';
import 'package:nafar/features/talents/presentation/talents_screen.dart';

import 'helpers.dart';
import 'tus_uploader_test.dart' show FlakyServer, MemorySource;

final _open = Competition(
  id: 'c1',
  title: 'Concours régional (démo)',
  description: '',
  riwaya: 'hafs',
  status: CompetitionStatus.open,
  closesAt: DateTime.now().add(const Duration(days: 10)),
);

class FakeTalentsRepository extends TalentsRepository {
  FakeTalentsRepository({this.server}) : super(Dio());

  FlakyServer? server;
  final candidatesList = <Candidate>[];
  final subs = <TalentSubmission>[];
  final created = <Map<String, Object?>>[];
  final revoked = <String>[];

  @override
  Future<List<Competition>> competitions() async => <Competition>[_open];

  @override
  Future<List<Candidate>> candidates() async => List.of(candidatesList);

  @override
  Future<List<TalentSubmission>> submissions() async => List.of(subs);

  @override
  Future<Candidate> createCandidate({
    required bool isSelf,
    required String fullName,
    required DateTime birthDate,
    required String region,
    bool consent = false,
  }) async {
    created.add(<String, Object?>{
      'isSelf': isSelf,
      'name': fullName,
      'consent': consent,
    });
    final c = Candidate(
      id: 'k${candidatesList.length}',
      isSelf: isSelf,
      fullName: fullName,
      birthDate: birthDate,
      region: region,
      isMinor: !isSelf,
      consentActive: !isSelf && consent,
    );
    candidatesList.add(c);
    return c;
  }

  @override
  Future<TalentSubmission> apply(
      String competitionId, String candidateId, String riwaya) async {
    final s = _sub('s${subs.length}', SubmissionStatus.uploading,
        candidateName:
            candidatesList.firstWhere((c) => c.id == candidateId).fullName);
    subs.add(s);
    return s;
  }

  @override
  Future<Candidate> revokeConsent(String candidateId) async {
    revoked.add(candidateId);
    final i = candidatesList.indexWhere((c) => c.id == candidateId);
    final c = candidatesList[i];
    candidatesList[i] = Candidate(
      id: c.id,
      isSelf: c.isSelf,
      fullName: c.fullName,
      birthDate: c.birthDate,
      region: c.region,
      isMinor: c.isMinor,
      consentActive: false,
    );
    return candidatesList[i];
  }

  @override
  TusUploader uploader() => TusUploader(server!,
      chunkSize: 1000, backoff: (_) => Duration.zero, maxRetries: 2);
}

TalentSubmission _sub(String id, SubmissionStatus status,
        {String candidateName = 'Moussa (fictif)',
        String? decision,
        List<String>? feedback}) =>
    TalentSubmission(
      id: id,
      competitionId: 'c1',
      competitionTitle: 'Concours régional (démo)',
      competitionStatus: decision == null
          ? CompetitionStatus.open
          : CompetitionStatus.published,
      candidateId: 'k0',
      candidateName: candidateName,
      status: status,
      decision: decision,
      feedback: feedback,
    );

Future<void> _pump(WidgetTester tester, Widget screen,
    FakeTalentsRepository repo, UploadSource? file) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(
    screen,
    overrides: <Override>[
      talentsRepositoryProvider.overrideWithValue(repo),
      audioPickerProvider.overrideWithValue(() async => file),
    ],
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a parent applies for a child only after ticking the consent',
      (tester) async {
    final repo = FakeTalentsRepository();
    await _pump(tester, const ApplyTalentScreen(), repo, null);
    await tester.tap(find.byKey(const Key('talents-competition-c1')));
    await tester.tap(find.byKey(const Key('talents-who-child')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('talents-consent-text')), findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('talents-name')), 'Moussa (fictif)');
    await tester.enterText(find.byKey(const Key('talents-region')), 'Louga');
    await tester.tap(find.byKey(const Key('talents-birth')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    FilledButton submit() =>
        tester.widget<FilledButton>(find.byKey(const Key('talents-submit')));
    expect(submit().onPressed, isNull); // no consent yet
    await tester.tap(find.byKey(const Key('talents-consent')));
    await tester.pumpAndSettle();
    expect(submit().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('talents-submit')));
    await tester.pumpAndSettle();
    expect(repo.created.single, <String, Object?>{
      'isSelf': false,
      'name': 'Moussa (fictif)',
      'consent': true
    });
    expect(repo.subs, hasLength(1));
  });

  testWidgets('the recording is sent in pieces and resumes after a cut',
      (tester) async {
    final server = FlakyServer(cutOnPatch: <int>{2, 3, 4});
    final repo = FakeTalentsRepository(server: server)
      ..subs.add(_sub('s0', SubmissionStatus.uploading));
    final file = MemorySource(Uint8List(5000));
    await _pump(tester, const TalentsScreen(), repo, file);
    expect(find.text('Envoyer l\'enregistrement'), findsOneWidget);
    await tester.tap(find.byKey(const Key('talents-send-s0')));
    await tester.pumpAndSettle();
    // Three cuts in a row: it stops, keeps what was sent and offers to resume.
    expect(find.byKey(const Key('talents-upload-failed-s0')), findsOneWidget);
    expect(find.text('Envoi : 20 %'), findsOneWidget);
    expect(find.text('Reprendre l\'envoi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('talents-send-s0')));
    await tester.pumpAndSettle();
    expect(server.received.length, 5000);
    expect(server.creates, 2); // the same upload found again, not restarted
  });

  testWidgets('feedback appears once results are published', (tester) async {
    final repo = FakeTalentsRepository()
      ..subs.add(_sub('s0', SubmissionStatus.ready,
          decision: 'qualified',
          feedback: <String>[
            'Belle maîtrise du tajwid.',
            'Souffle régulier.'
          ]));
    await _pump(tester, const TalentsScreen(), repo, null);
    expect(find.text('Qualifié(e)'), findsOneWidget);
    expect(find.text('« Belle maîtrise du tajwid. »'), findsOneWidget);
    expect(find.text('Transmise au jury'), findsOneWidget);
  });

  testWidgets('a parent can withdraw consent, after confirming',
      (tester) async {
    final repo = FakeTalentsRepository();
    await repo.createCandidate(
        isSelf: false,
        fullName: 'Awa (fictive)',
        birthDate: DateTime(2014),
        region: 'Thiès',
        consent: true);
    await _pump(tester, const TalentsScreen(), repo, null);
    expect(find.text('Votre accord parental est en vigueur.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('talents-revoke-k0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('talents-revoke-confirm')));
    await tester.pumpAndSettle();
    expect(repo.revoked, <String>['k0']);
    expect(find.text('Accord parental retiré.'), findsOneWidget);
  });
}
