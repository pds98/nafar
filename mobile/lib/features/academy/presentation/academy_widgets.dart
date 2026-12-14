import 'package:flutter/material.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/models/academy.dart';
import '../../../core/widgets/error_view.dart';

/// Native names: a course's teaching language is shown in its own language.
const academyLanguageNames = <String, String>{
  'fr': 'Français',
  'en': 'English',
  'ar': 'العربية',
  'wo': 'Wolof',
};

String riwayaName(String r) => r == 'warsh' ? 'Warsh' : 'Hafs';

String levelName(BuildContext context, String level) {
  final l10n = context.l10n;
  return switch (level) {
    'intermediate' => l10n.academyLevelIntermediate,
    'advanced' => l10n.academyLevelAdvanced,
    _ => l10n.academyLevelBeginner,
  };
}

/// "Al-Faatiha · الفَاتِحة — sourate entière" or "… — versets 1 à 20".
String stepTitle(BuildContext context, CourseStep step, List<Surah>? surahs) {
  final l10n = context.l10n;
  final range = step.isWholeSurah(surahs)
      ? l10n.academyWholeSurah
      : l10n.academyVerses(step.ayahFrom, step.ayahTo);
  return '${step.surahName(surahs)} — $range';
}

String stepStateLabel(BuildContext context, MemoState? s) {
  final l10n = context.l10n;
  return switch (s) {
    MemoState.learning => l10n.academyStepLearning,
    MemoState.ready => l10n.academyStepReady,
    MemoState.validated => l10n.academyStepValidated,
    null => l10n.academyStepNotStarted,
  };
}

/// Academy error codes first, then the app-wide messages.
String academyError(BuildContext context, Object error) {
  final l10n = context.l10n;
  return switch (ApiException.from(error).code) {
    'course_full' => l10n.academyErrFull,
    'already_enrolled' => l10n.academyErrAlreadyEnrolled,
    'age_out_of_range' => l10n.academyErrAge,
    'adult_learns_alone' => l10n.academyErrAdult,
    _ => errorMessage(context, error),
  };
}
