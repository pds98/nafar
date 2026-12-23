import 'json.dart';

/// What to correct in one word: another letter, a vowel, a length, a nasal sound...
class ReciteNote {
  const ReciteNote({required this.kind, this.expected = '', this.heard = ''});

  factory ReciteNote.fromJson(Json j) =>
      ReciteNote(kind: jString(j, 'kind'), expected: jString(j, 'expected'), heard: jString(j, 'heard'));

  final String kind;
  final String expected;
  final String heard;
}

/// ok; mistake (another sound, a word left out: red dot); refine (length, nasal sound: gold dot).
enum WordStatus { ok, mistake, refine }

/// A word of the passage: its verse and its place in the verse's text (split on spaces, from 0).
typedef WordRef = ({int verse, int word});

class WordVerdict {
  const WordVerdict({required this.ref, required this.status, this.notes = const <ReciteNote>[]});

  factory WordVerdict.fromJson(Json j) => WordVerdict(
        ref: (verse: jInt(j, 'verse'), word: jInt(j, 'word')),
        status: WordStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => WordStatus.ok),
        notes: asJsonList(j['notes']).map(ReciteNote.fromJson).toList(),
      );

  final WordRef ref;
  final WordStatus status;
  final List<ReciteNote> notes;
}

/// The server's answer for one phrase.
class PhraseCheck {
  const PhraseCheck({required this.recognised, required this.cursor, required this.total, required this.words,
      this.next});

  factory PhraseCheck.fromJson(Json j) => PhraseCheck(
        recognised: j['recognised'] == true,
        cursor: jInt(j, 'cursor'),
        total: jInt(j, 'total'),
        next: j['next_verse'] == null ? null : (verse: jInt(j, 'next_verse'), word: jInt(j, 'next_word')),
        words: asJsonList(j['words']).map(WordVerdict.fromJson).toList(),
      );

  final bool recognised;

  /// The next word expected, sent back with the next phrase.
  final int cursor;
  final int total;

  /// The word expected next (null: the passage is finished).
  final WordRef? next;
  final List<WordVerdict> words;
}

/// Where a word is in the reciter's recording of its verse (seconds).
class WordTime {
  const WordTime({required this.word, required this.start, required this.end});

  factory WordTime.fromJson(Json j) => WordTime(
        word: jInt(j, 'word'),
        start: (j['start'] as num?)?.toDouble() ?? 0,
        end: (j['end'] as num?)?.toDouble() ?? 0,
      );

  final int word;
  final double start;
  final double end;
}
