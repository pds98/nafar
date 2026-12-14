import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/academy.dart';
import '../data/academy_repository.dart';

class AcademyState {
  const AcademyState({
    this.loading = true,
    this.courses = const <Course>[],
    this.learners = const <Learner>[],
    this.enrollments = const <Enrollment>[],
    this.surahs = const <String, List<Surah>>{},
    this.error,
  });

  final bool loading;
  final List<Course> courses;
  final List<Learner> learners;
  final List<Enrollment> enrollments;

  /// Surah metadata by riwaya ("hafs", "warsh"): verse counts differ.
  final Map<String, List<Surah>> surahs;
  final Object? error;

  int get reviewsDue => enrollments.fold(0, (n, e) => n + e.reviewsDue);

  Course? course(String id) {
    for (final c in courses) {
      if (c.id == id) return c;
    }
    for (final e in enrollments) {
      if (e.course.id == id) return e.course;
    }
    return null;
  }

  Enrollment? enrollment(String id) {
    for (final e in enrollments) {
      if (e.id == id) return e;
    }
    return null;
  }

  AcademyState copyWith({
    bool? loading,
    List<Course>? courses,
    List<Learner>? learners,
    List<Enrollment>? enrollments,
    Map<String, List<Surah>>? surahs,
    Object? error,
    bool clearError = false,
  }) =>
      AcademyState(
        loading: loading ?? this.loading,
        courses: courses ?? this.courses,
        learners: learners ?? this.learners,
        enrollments: enrollments ?? this.enrollments,
        surahs: surahs ?? this.surahs,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Courses, the learners this account manages (self and children), their
/// enrollments and memorisation progress.
class AcademyController extends StateNotifier<AcademyState> {
  AcademyController(this._repo) : super(const AcademyState()) {
    unawaited(load());
  }

  final AcademyRepository _repo;

  void _patch(AcademyState Function(AcademyState) f) {
    if (mounted) state = f(state);
  }

  Future<void> load() async {
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        _repo.courses(),
        _repo.learners(),
        _repo.enrollments(),
      ]);
      final courses = results[0] as List<Course>;
      final enrollments = results[2] as List<Enrollment>;
      final riwayat = <String>{
        for (final c in courses) c.riwaya,
        for (final e in enrollments) e.course.riwaya,
      };
      final surahs = Map<String, List<Surah>>.of(state.surahs);
      for (final r in riwayat.where((r) => !surahs.containsKey(r))) {
        surahs[r] = await _repo.surahs(r);
      }
      _patch((s) => s.copyWith(
            loading: false,
            courses: courses,
            learners: results[1] as List<Learner>,
            enrollments: enrollments,
            surahs: surahs,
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

  /// Enrolls an existing learner ([learnerId]) or a new one ([isSelf],
  /// [fullName], [birthDate]). [consent]: the parent accepted the text.
  Future<bool> enroll({
    required String courseId,
    String? learnerId,
    bool isSelf = true,
    String? fullName,
    DateTime? birthDate,
    bool consent = false,
  }) =>
      _run(() async {
        var id = learnerId;
        if (id == null) {
          final created = await _repo.createLearner(
            isSelf: isSelf,
            fullName: fullName ?? '',
            birthDate: birthDate ?? DateTime(2000),
          );
          id = created.id;
        }
        await _repo.enroll(courseId, id, consent: consent);
      });

  Future<bool> setStepState(String enrollmentId, String stepId, MemoState s) =>
      _run(() => _repo.setStepState(enrollmentId, stepId, s.name));

  Future<bool> review(String enrollmentId, String stepId,
          {required bool good}) =>
      _run(() => _repo.review(enrollmentId, stepId, good ? 'good' : 'hard'));

  Future<bool> withdraw(String enrollmentId) =>
      _run(() => _repo.withdraw(enrollmentId));
}

final academyControllerProvider =
    StateNotifierProvider.autoDispose<AcademyController, AcademyState>(
  (ref) => AcademyController(ref.watch(academyRepositoryProvider)),
);
