import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/mushaf.dart';

/// One verse being learned by heart. [step] 0: still learning; 1 and more: learned, to review on
/// [due] (the gaps grow each time it is remembered).
class MemoEntry {
  const MemoEntry({required this.step, required this.due, this.learnedAt});

  factory MemoEntry.fromJson(Map<String, dynamic> j) => MemoEntry(
        step: j['step'] as int? ?? 0,
        due: DateTime.parse(j['due'] as String),
        learnedAt: j['learned_at'] == null ? null : DateTime.parse(j['learned_at'] as String),
      );

  final int step;
  final DateTime due;
  final DateTime? learnedAt;

  bool get learned => step > 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'step': step,
        'due': due.toIso8601String(),
        if (learnedAt != null) 'learned_at': learnedAt!.toIso8601String(),
      };
}

/// Reading and memorisation, kept on this phone only (works without network, nothing sent).
class QuranProgress {
  const QuranProgress({
    this.last,
    this.lastPage,
    this.lastAt,
    this.dailyGoal = 0,
    this.days = const <String, Set<int>>{},
    this.memo = const <String, MemoEntry>{},
  });

  factory QuranProgress.fromJson(Map<String, dynamic> j) {
    final last = j['last'] as Map<String, dynamic>?;
    return QuranProgress(
      last: last == null ? null : (surah: last['surah'] as int, verse: last['verse'] as int),
      lastPage: j['last_page'] as int?,
      lastAt: j['last_at'] == null ? null : DateTime.parse(j['last_at'] as String),
      dailyGoal: j['daily_goal'] as int? ?? 0,
      days: <String, Set<int>>{
        for (final e in (j['days'] as Map<String, dynamic>? ?? const <String, dynamic>{}).entries)
          e.key: <int>{for (final p in e.value as List<dynamic>) p as int},
      },
      memo: <String, MemoEntry>{
        for (final e in (j['memo'] as Map<String, dynamic>? ?? const <String, dynamic>{}).entries)
          e.key: MemoEntry.fromJson(e.value as Map<String, dynamic>),
      },
    );
  }

  /// Where the person stopped.
  final VerseRef? last;
  final int? lastPage;
  final DateTime? lastAt;

  /// Pages a day (0: no goal).
  final int dailyGoal;

  /// Pages read each day ('2026-12-21' → pages), the last 90 days.
  final Map<String, Set<int>> days;

  /// Verses being learned, by 'surah:verse'.
  final Map<String, MemoEntry> memo;

  static String keyOf(VerseRef v) => '${v.surah}:${v.verse}';
  static VerseRef refOf(String key) {
    final p = key.split(':');
    return (surah: int.parse(p[0]), verse: int.parse(p[1]));
  }

  MemoEntry? entry(VerseRef v) => memo[keyOf(v)];

  QuranProgress copyWith({
    VerseRef? last,
    int? lastPage,
    DateTime? lastAt,
    int? dailyGoal,
    Map<String, Set<int>>? days,
    Map<String, MemoEntry>? memo,
  }) =>
      QuranProgress(
        last: last ?? this.last,
        lastPage: lastPage ?? this.lastPage,
        lastAt: lastAt ?? this.lastAt,
        dailyGoal: dailyGoal ?? this.dailyGoal,
        days: days ?? this.days,
        memo: memo ?? this.memo,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (last != null) 'last': <String, int>{'surah': last!.surah, 'verse': last!.verse},
        if (lastPage != null) 'last_page': lastPage,
        if (lastAt != null) 'last_at': lastAt!.toIso8601String(),
        'daily_goal': dailyGoal,
        'days': <String, dynamic>{for (final e in days.entries) e.key: (e.value.toList()..sort())},
        'memo': <String, dynamic>{for (final e in memo.entries) e.key: e.value.toJson()},
      };
}

abstract class ProgressStore {
  QuranProgress read();
  Future<void> write(QuranProgress p);
}

class MemoryProgressStore implements ProgressStore {
  MemoryProgressStore([this._p = const QuranProgress()]);
  QuranProgress _p;

  @override
  QuranProgress read() => _p;

  @override
  Future<void> write(QuranProgress p) async => _p = p;
}

class SharedPrefsProgressStore implements ProgressStore {
  SharedPrefsProgressStore(this._sp, {String? account})
      : _key = account == null ? 'nafar.quran_progress' : 'nafar.quran_progress.v2.$account';

  static Future<SharedPrefsProgressStore> open() async =>
      SharedPrefsProgressStore(await SharedPreferences.getInstance());

  final String _key;
  final SharedPreferences _sp;

  @override
  QuranProgress read() {
    final raw = _sp.getString(_key);
    if (raw == null) return const QuranProgress();
    try {
      return QuranProgress.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return const QuranProgress();
    }
  }

  @override
  Future<void> write(QuranProgress p) => _sp.setString(_key, jsonEncode(p.toJson()));
}

/// Overridden in main() with the phone's storage; in memory otherwise.
final progressStoreProvider = Provider<ProgressStore>((ref) => MemoryProgressStore());
