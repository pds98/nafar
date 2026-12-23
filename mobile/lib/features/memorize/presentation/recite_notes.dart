import '../../../core/l10n/l10n.dart';
import '../../../core/models/recite.dart';

/// A remark in plain words: what was heard, and how to say it.
String noteText(AppLocalizations l10n, ReciteNote n) {
  final vowel = switch (n.expected) {
    '\u064E' => l10n.lessonVowelA,
    '\u064F' => l10n.lessonVowelU,
    '\u0650' => l10n.lessonVowelI,
    _ => null,
  };
  // Arabic letters inside a sentence written from left to right (or the reverse) keep their order
  String letters(String s) => '\u2068$s\u2069';
  return switch (n.kind) {
    'missing' => l10n.lessonNoteMissing,
    'letter' => l10n.lessonNoteLetter(letters(n.heard), letters(n.expected)),
    'dropped' => l10n.lessonNoteDropped(letters(n.expected)),
    'added' => l10n.lessonNoteAdded(letters(n.heard)),
    'double' => l10n.lessonNoteDouble,
    'short' => l10n.lessonNoteShort,
    'long' => l10n.lessonNoteLong,
    'uneven' => l10n.lessonNoteUneven,
    'nasal' => l10n.lessonNoteNasal,
    'clear_n' => l10n.lessonNoteClearN,
    'bounce' => l10n.lessonNoteBounce,
    _ => vowel == null ? l10n.lessonNoteVowel : l10n.lessonNoteVowelIs(vowel),
  };
}
