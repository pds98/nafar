import 'json.dart';

/// Nafar Academy. Courses only reference verses (surah, first and last verse)
/// in one riwaya; no Quranic text travels here. Progress is private: no
/// ranking between learners.
enum MemoState { learning, ready, validated }

MemoState? _memoState(String? raw) => switch (raw) {
      'learning' => MemoState.learning,
      'ready' => MemoState.ready,
      'validated' => MemoState.validated,
      _ => null,
    };

/// Verified metadata (quran-meta, MIT): names and the verse count in the
/// requested riwaya's own counting.
class Surah {
  const Surah({
    required this.number,
    required this.nameAr,
    required this.nameTranslit,
    required this.ayahs,
  });

  factory Surah.fromJson(Json j) => Surah(
        number: jInt(j, 'number'),
        nameAr: jString(j, 'name_ar'),
        nameTranslit: jString(j, 'name_translit'),
        ayahs: jInt(j, 'ayahs'),
      );

  final int number;
  final String nameAr;
  final String nameTranslit;
  final int ayahs;
}

class CourseStep {
  const CourseStep({
    required this.id,
    required this.position,
    required this.surah,
    required this.ayahFrom,
    required this.ayahTo,
  });

  factory CourseStep.fromJson(Json j) => CourseStep(
        id: jString(j, 'id'),
        position: jInt(j, 'position'),
        surah: jInt(j, 'surah'),
        ayahFrom: jInt(j, 'ayah_from'),
        ayahTo: jInt(j, 'ayah_to'),
      );

  final String id;
  final int position;
  final int surah;
  final int ayahFrom;
  final int ayahTo;

  /// "Al-Faatiha · الفَاتِحة" and, for part of a surah, "1–20".
  String surahName(List<Surah>? surahs) {
    final s = (surahs != null && surah >= 1 && surah <= surahs.length)
        ? surahs[surah - 1]
        : null;
    return s == null ? '$surah' : '$surah. ${s.nameTranslit} · ${s.nameAr}';
  }

  bool isWholeSurah(List<Surah>? surahs) {
    final s = (surahs != null && surah >= 1 && surah <= surahs.length)
        ? surahs[surah - 1]
        : null;
    return s != null && ayahFrom == 1 && ayahTo == s.ayahs;
  }
}

class Course {
  const Course({
    required this.id,
    required this.teacherName,
    required this.title,
    required this.description,
    required this.riwaya,
    required this.level,
    required this.language,
    required this.mode,
    required this.seatsLeft,
    required this.steps,
    this.minAge,
    this.maxAge,
  });

  factory Course.fromJson(Json j) => Course(
        id: jString(j, 'id'),
        teacherName: jString(j, 'teacher_name'),
        title: jString(j, 'title'),
        description: jString(j, 'description'),
        riwaya: jString(j, 'riwaya', 'hafs'),
        level: jString(j, 'level', 'beginner'),
        language: jString(j, 'language', 'fr'),
        mode: jString(j, 'mode'),
        seatsLeft: jInt(j, 'seats_left'),
        minAge: jIntOrNull(j, 'min_age'),
        maxAge: jIntOrNull(j, 'max_age'),
        steps: jList(j, 'steps').map(CourseStep.fromJson).toList(),
      );

  final String id;
  final String teacherName;
  final String title;
  final String description;

  /// "hafs" or "warsh": a course never mixes them.
  final String riwaya;

  /// beginner, intermediate or advanced.
  final String level;
  final String language;
  final String mode;
  final int seatsLeft;
  final int? minAge;
  final int? maxAge;
  final List<CourseStep> steps;
}

class Learner {
  const Learner({
    required this.id,
    required this.isSelf,
    required this.fullName,
    required this.isMinor,
  });

  factory Learner.fromJson(Json j) => Learner(
        id: jString(j, 'id'),
        isSelf: j['is_self'] == true,
        fullName: jString(j, 'full_name'),
        isMinor: j['is_minor'] == true,
      );

  final String id;
  final bool isSelf;
  final String fullName;
  final bool isMinor;
}

class StepProgress {
  const StepProgress({
    required this.stepId,
    this.state,
    this.teacherNote = '',
    this.nextReviewAt,
    this.reviewDue = false,
  });

  factory StepProgress.fromJson(Json j) => StepProgress(
        stepId: jString(j, 'step_id'),
        state: _memoState(jStringOrNull(j, 'state')),
        teacherNote: jString(j, 'teacher_note'),
        nextReviewAt: jDate(j, 'next_review_at'),
        reviewDue: j['review_due'] == true,
      );

  final String stepId;

  /// null: not started.
  final MemoState? state;
  final String teacherNote;
  final DateTime? nextReviewAt;
  final bool reviewDue;
}

class Enrollment {
  const Enrollment({
    required this.id,
    required this.course,
    required this.learner,
    required this.progress,
  });

  factory Enrollment.fromJson(Json j) => Enrollment(
        id: jString(j, 'id'),
        course: Course.fromJson(jMap(j, 'course')),
        learner: Learner.fromJson(jMap(j, 'learner')),
        progress: jList(j, 'progress').map(StepProgress.fromJson).toList(),
      );

  final String id;
  final Course course;
  final Learner learner;
  final List<StepProgress> progress;

  int get validated =>
      progress.where((p) => p.state == MemoState.validated).length;
  int get reviewsDue => progress.where((p) => p.reviewDue).length;

  StepProgress progressOf(String stepId) => progress.firstWhere(
        (p) => p.stepId == stepId,
        orElse: () => StepProgress(stepId: stepId),
      );
}
