import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/impact.dart';
import 'package:nafar/features/impact/data/impact_repository.dart';
import 'package:nafar/features/impact/presentation/impact_screen.dart';
import 'package:nafar/features/impact/presentation/my_daaras_screen.dart';
import 'package:nafar/features/impact/presentation/need_screen.dart';

import 'helpers.dart';

// Fictional demo data. No child's name or photo exists in this model.
const _need = Need(
  id: 'n1',
  daaraId: 'd1',
  daaraName: 'Daara fictif de Ndiaganiao',
  city: 'Ndiaganiao',
  region: 'Thiès',
  title: 'Lampes solaires (démo)',
  category: 'lighting',
  targetXof: 100000,
  pledgedXof: 97000,
  learnersHelped: 60,
);

const _daaras = <Daara>[
  Daara(
      id: 'd2', name: 'Daara fictif de Mboro', region: 'Thiès', city: 'Mboro'),
  Daara(
      id: 'd1',
      name: 'Daara fictif de Ndiaganiao',
      region: 'Thiès',
      city: 'Ndiaganiao'),
];

class FakeImpactRepository extends ImpactRepository {
  FakeImpactRepository() : super(Dio());

  final calls = <String>[];
  final mine = <DaaraDetail>[];

  @override
  Future<ImpactSummary> summary() async =>
      const ImpactSummary(daaras: 2, openNeeds: 1, closedNeeds: 3);

  @override
  Future<List<Need>> needs() async => <Need>[_need];

  @override
  Future<Need> need(String id) async => _need;

  @override
  Future<List<Daara>> daaras() async => _daaras;

  @override
  Future<List<Pledge>> myPledges() async => const <Pledge>[];

  @override
  Future<List<DaaraDetail>> myDaaras() async => List.of(mine);

  @override
  Future<Pledge> pledge(String needId, int amountXof,
      {required String idempotencyKey}) async {
    calls.add('pledge:$needId:$amountXof');
    return Pledge(id: 'p1', amountXof: amountXof, need: _need);
  }

  @override
  Future<void> proposeDaara({
    required String name,
    required String region,
    required String city,
    String description = '',
    int learnersCount = 0,
    int teachersCount = 0,
  }) async {
    calls.add('daara:$name:$city:$region:$learnersCount');
    mine.add(DaaraDetail(
        daara: Daara(
            id: 'd9',
            name: name,
            region: region,
            city: city,
            status: 'pending',
            isMine: true)));
  }
}

Future<void> _pump(
    WidgetTester tester, Widget screen, FakeImpactRepository repo,
    {Locale locale = const Locale('fr')}) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(
    screen,
    locale: locale,
    overrides: <Override>[impactRepositoryProvider.overrideWithValue(repo)],
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('needs, daaras and the simulated notice; no ranking',
      (tester) async {
    await _pump(tester, const ImpactScreen(), FakeImpactRepository());
    expect(find.byKey(const Key('impact-need-n1')), findsOneWidget);
    expect(find.text('Promesses simulées : aucun argent ne circule'),
        findsOneWidget);
    expect(find.textContaining('Apprenants aidés : 60'), findsOneWidget,
        reason: 'a need says how many learners, never who');
    // daaras keep the server's alphabetical order
    final mboro = tester.getTopLeft(find.byKey(const Key('impact-daara-d2')));
    final ndiag = tester.getTopLeft(find.byKey(const Key('impact-daara-d1')));
    expect(mboro.dy, lessThan(ndiag.dy));
    expect(find.textContaining('Classement'), findsNothing);
    expect(find.byKey(const Key('impact-represent')), findsOneWidget);
  });

  testWidgets('a promise never exceeds what is missing', (tester) async {
    final repo = FakeImpactRepository();
    await _pump(tester, const NeedScreen(needId: 'n1'), repo);
    final pledge = find.byKey(const Key('impact-pledge'));
    expect(tester.widget<FilledButton>(pledge).onPressed, isNull);
    // only 3 000 FCFA are missing: 5 000 and 10 000 are not offered
    expect(find.byKey(const Key('impact-amount-1000')), findsOneWidget);
    expect(find.byKey(const Key('impact-amount-2500')), findsOneWidget);
    expect(find.byKey(const Key('impact-amount-5000')), findsNothing);
    await tester.enterText(
        find.byKey(const Key('impact-amount-custom')), '4000');
    await tester.pumpAndSettle();
    expect(
        find.text('Ce montant dépasse ce qui manque encore.'), findsOneWidget);
    expect(tester.widget<FilledButton>(pledge).onPressed, isNull);
    await tester.tap(find.byKey(const Key('impact-amount-2500')));
    await tester.pumpAndSettle();
    await tester.tap(pledge);
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['pledge:n1:2500']);
  });

  testWidgets('a representative must confirm age and accept the charter',
      (tester) async {
    final repo = FakeImpactRepository();
    await _pump(tester, const MyDaarasScreen(), repo);
    expect(find.byKey(const Key('impact-no-daara-yet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('impact-propose')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('impact-daara-name')), 'Daara fictif de Pire');
    await tester.enterText(find.byKey(const Key('impact-daara-city')), 'Pire');
    await tester.enterText(
        find.byKey(const Key('impact-daara-region')), 'Thiès');
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('impact-daara-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byKey(const Key('impact-adult')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byKey(const Key('impact-charter')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(repo.calls, <String>['daara:Daara fictif de Pire:Pire:Thiès:0']);
    expect(find.byKey(const Key('impact-my-daara-d9')), findsOneWidget);
    expect(find.text('En attente du comité'), findsOneWidget);
  });

  testWidgets('Arabic is right-to-left, Wolof is translated', (tester) async {
    await _pump(tester, const ImpactScreen(), FakeImpactRepository(),
        locale: const Locale('ar'));
    expect(find.text('ادعم الدارات'), findsOneWidget);
    expect(
        Directionality.of(
            tester.element(find.byKey(const Key('impact-need-n1')))),
        TextDirection.rtl);
    await _pump(tester, const ImpactScreen(), FakeImpactRepository(),
        locale: const Locale('wo'));
    expect(find.text('Dimbali daara yi'), findsOneWidget);
  });
}
