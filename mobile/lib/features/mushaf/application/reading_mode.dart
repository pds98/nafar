import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the Quran is shown in the reader: chosen when the Quran opens, kept on the phone.
enum QuranReadingMode {
  /// The Arabic text only.
  arabic,

  /// The Arabic text with the translation of the meaning under each verse.
  arabicMeaning,

  /// The translation of the meaning only.
  meaning,

  /// The reading in Latin letters only (Tanzil transliteration).
  phonetic,

  /// Arabic, then the reading in Latin letters, then the translation.
  all;

  bool get showsArabic => this == arabic || this == arabicMeaning || this == all;
  bool get showsMeaning => this == arabicMeaning || this == meaning || this == all;
  bool get showsPhonetic => this == phonetic || this == all;

  static QuranReadingMode parse(String? name) =>
      QuranReadingMode.values.where((m) => m.name == name).firstOrNull ?? QuranReadingMode.arabicMeaning;
}

class ReadingPrefs {
  const ReadingPrefs({this.mode = QuranReadingMode.arabicMeaning, this.askEachTime = true});

  final QuranReadingMode mode;

  /// Ask again each time the Quran is opened (the person can turn it off in the sheet).
  final bool askEachTime;
}

class ReadingModeController extends StateNotifier<ReadingPrefs> {
  ReadingModeController() : super(const ReadingPrefs()) {
    loaded = _load();
  }

  static const _modeKey = 'nafar.quran_reading_mode';
  static const _askKey = 'nafar.quran_reading_ask';

  /// Completes once the saved choice is read (or there is none).
  late final Future<void> loaded;

  Future<void> _load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      if (!mounted) return;
      state = ReadingPrefs(
          mode: QuranReadingMode.parse(sp.getString(_modeKey)), askEachTime: sp.getBool(_askKey) ?? true);
    } catch (_) {
      // No storage: keep the default.
    }
  }

  Future<void> choose(QuranReadingMode mode) async {
    state = ReadingPrefs(mode: mode, askEachTime: state.askEachTime);
    try {
      await (await SharedPreferences.getInstance()).setString(_modeKey, mode.name);
    } catch (_) {}
  }

  Future<void> setAskEachTime(bool ask) async {
    state = ReadingPrefs(mode: state.mode, askEachTime: ask);
    try {
      await (await SharedPreferences.getInstance()).setBool(_askKey, ask);
    } catch (_) {}
  }
}

final readingModeProvider =
    StateNotifierProvider<ReadingModeController, ReadingPrefs>((_) => ReadingModeController());
