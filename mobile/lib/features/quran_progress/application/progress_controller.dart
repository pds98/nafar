import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/mushaf.dart';
import '../data/progress_store.dart';

/// The day of [t] as 'yyyy-mm-dd' (the phone's own day).
String dayOf(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

DateTime _midnight(DateTime t) => DateTime(t.year, t.month, t.day);

/// Reading (where I stopped, pages a day, days in a row) and learning by heart (verses learned,
/// reviews spaced out a little more each time they are remembered).
class ProgressController extends StateNotifier<QuranProgress> {
  ProgressController(this._store, {DateTime Function()? now})
      : _now = now ?? DateTime.now,
        super(_store.read());

  final ProgressStore _store;
  final DateTime Function() _now;

  /// Days until the next review, after each successful one.
  static const gaps = <int>[1, 3, 7, 14, 30, 60, 120];
  static const keepDays = 90;

  DateTime get today => _midnight(_now());

  void _set(QuranProgress p) {
    state = p;
    _store.write(p);
  }

  /// A page of the mushaf was opened; [first] is its first verse.
  void readPage(int page, VerseRef? first) {
    final now = _now();
    final key = dayOf(now);
    if (state.lastPage == page && (state.days[key]?.contains(page) ?? false) &&
        (first == null || state.last != null)) return;
    final cutoff = dayOf(DateTime(now.year, now.month, now.day - keepDays + 1));
    final days = <String, Set<int>>{
      for (final e in state.days.entries)
        if (e.key.compareTo(cutoff) >= 0 && e.key.compareTo(key) <= 0) e.key: e.value,
    };
    days[key] = <int>{...?days[key], page};
    final keepVerse = state.lastPage == page && state.last != null; // a verse chosen on this page stays
    _set(state.copyWith(
        last: keepVerse ? state.last : first, lastPage: page, lastAt: now, days: days));
  }

  /// A verse was heard or chosen (in the book or the surah).
  void readVerse(VerseRef v, {int? page}) => _set(state.copyWith(last: v, lastPage: page, lastAt: _now()));

  void setGoal(int pages) => _set(state.copyWith(dailyGoal: pages.clamp(0, 604)));

  int get pagesToday => state.days[dayOf(_now())]?.length ?? 0;

  /// Days in a row with at least one page, up to today (or yesterday, if not read yet today).
  int get streak {
    var d = today;
    if (!(state.days[dayOf(d)]?.isNotEmpty ?? false)) d = DateTime(d.year, d.month, d.day - 1);
    var n = 0;
    while (state.days[dayOf(d)]?.isNotEmpty ?? false) {
      n++;
      d = DateTime(d.year, d.month, d.day - 1);
    }
    return n;
  }

  // ------------------------------------------------------------ learning by heart
  Map<String, MemoEntry> _memo() => Map<String, MemoEntry>.of(state.memo);

  /// I am learning this verse.
  void learning(VerseRef v) {
    final m = _memo()..[QuranProgress.keyOf(v)] = MemoEntry(step: 0, due: today);
    _set(state.copyWith(memo: m));
  }

  /// I know this verse by heart: first review tomorrow.
  void learned(VerseRef v) {
    final m = _memo()
      ..[QuranProgress.keyOf(v)] = MemoEntry(step: 1, due: today.add(Duration(days: gaps[0])), learnedAt: _now());
    _set(state.copyWith(memo: m));
  }

  /// A review: remembered, the next one comes later; forgotten, again tomorrow.
  void reviewed(VerseRef v, {required bool remembered}) {
    final e = state.entry(v);
    if (e == null) return;
    final step = remembered ? (e.step + 1).clamp(1, gaps.length) : 1;
    final m = _memo()
      ..[QuranProgress.keyOf(v)] =
          MemoEntry(step: step, due: today.add(Duration(days: gaps[step - 1])), learnedAt: e.learnedAt ?? _now());
    _set(state.copyWith(memo: m));
  }

  void forget(VerseRef v) => _set(state.copyWith(memo: _memo()..remove(QuranProgress.keyOf(v))));

  /// Learned verses to review today (or late), oldest first.
  List<VerseRef> get dueToday {
    final t = today;
    final out = state.memo.entries.where((e) => e.value.learned && !e.value.due.isAfter(t)).toList()
      ..sort((a, b) => a.value.due.compareTo(b.value.due));
    return <VerseRef>[for (final e in out) QuranProgress.refOf(e.key)];
  }

  int get learnedCount => state.memo.values.where((e) => e.learned).length;
  int get learningCount => state.memo.values.where((e) => !e.learned).length;

  /// Per surah: (learned, learning), only surahs with at least one verse.
  Map<int, ({int learned, int learning})> get bySurah {
    final out = <int, ({int learned, int learning})>{};
    for (final e in state.memo.entries) {
      final s = QuranProgress.refOf(e.key).surah;
      final c = out[s] ?? (learned: 0, learning: 0);
      out[s] = e.value.learned ? (learned: c.learned + 1, learning: c.learning) : (learned: c.learned, learning: c.learning + 1);
    }
    return out;
  }
}

final progressProvider = StateNotifierProvider<ProgressController, QuranProgress>(
    (ref) => ProgressController(ref.watch(progressStoreProvider)));
