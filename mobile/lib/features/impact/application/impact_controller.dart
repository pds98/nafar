import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/impact.dart';
import '../data/impact_repository.dart';

class ImpactState {
  const ImpactState({
    this.loading = true,
    this.summary,
    this.needs = const <Need>[],
    this.daaras = const <Daara>[],
    this.pledges = const <Pledge>[],
    this.mine = const <DaaraDetail>[],
    this.error,
  });

  final bool loading;
  final ImpactSummary? summary;

  /// Open needs, newest first (never sorted by money raised).
  final List<Need> needs;

  /// Approved daaras, alphabetical.
  final List<Daara> daaras;
  final List<Pledge> pledges;

  /// Daaras this account represents, with all their needs.
  final List<DaaraDetail> mine;
  final Object? error;

  Need? need(String id) {
    for (final n in needs) {
      if (n.id == id) return n;
    }
    for (final p in pledges) {
      if (p.need.id == id) return p.need;
    }
    for (final d in mine) {
      for (final n in d.needs) {
        if (n.id == id) return n;
      }
    }
    return null;
  }

  ImpactState copyWith({
    bool? loading,
    ImpactSummary? summary,
    List<Need>? needs,
    List<Daara>? daaras,
    List<Pledge>? pledges,
    List<DaaraDetail>? mine,
    Object? error,
    bool clearError = false,
  }) =>
      ImpactState(
        loading: loading ?? this.loading,
        summary: summary ?? this.summary,
        needs: needs ?? this.needs,
        daaras: daaras ?? this.daaras,
        pledges: pledges ?? this.pledges,
        mine: mine ?? this.mine,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Needs to support, daaras, my (simulated) promises, and the daaras I
/// represent.
class ImpactController extends StateNotifier<ImpactState> {
  ImpactController(this._repo) : super(const ImpactState()) {
    unawaited(load());
  }

  final ImpactRepository _repo;

  void _patch(ImpactState Function(ImpactState) f) {
    if (mounted) state = f(state);
  }

  Future<void> load() async {
    try {
      final r = await Future.wait<Object>(<Future<Object>>[
        _repo.summary(),
        _repo.needs(),
        _repo.daaras(),
        _repo.myPledges(),
        _repo.myDaaras(),
      ]);
      _patch((s) => s.copyWith(
            loading: false,
            summary: r[0] as ImpactSummary,
            needs: r[1] as List<Need>,
            daaras: r[2] as List<Daara>,
            pledges: r[3] as List<Pledge>,
            mine: r[4] as List<DaaraDetail>,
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

  void clearError() => _patch((s) => s.copyWith(clearError: true));

  Future<bool> cancelPledge(String id) => _run(() => _repo.cancelPledge(id));

  Future<bool> proposeDaara({
    required String name,
    required String region,
    required String city,
    String description = '',
    int learnersCount = 0,
    int teachersCount = 0,
  }) =>
      _run(() => _repo.proposeDaara(
            name: name,
            region: region,
            city: city,
            description: description,
            learnersCount: learnersCount,
            teachersCount: teachersCount,
          ));

  Future<bool> createNeed(
    String daaraId, {
    required String title,
    required String category,
    required int targetXof,
    int learnersHelped = 0,
    String description = '',
  }) =>
      _run(() => _repo.createNeed(daaraId,
          title: title,
          category: category,
          targetXof: targetXof,
          learnersHelped: learnersHelped,
          description: description));

  Future<bool> closeNeed(String needId, String report) =>
      _run(() => _repo.closeNeed(needId, report));

  Future<bool> withdrawNeed(String needId) =>
      _run(() => _repo.withdrawNeed(needId));
}

final impactControllerProvider =
    StateNotifierProvider.autoDispose<ImpactController, ImpactState>(
  (ref) => ImpactController(ref.watch(impactRepositoryProvider)),
);
