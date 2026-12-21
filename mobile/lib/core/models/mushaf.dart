import 'json.dart';

/// A human reciter whose recordings are distributed free of charge online (EveryAyah.com,
/// MP3Quran.net). The app plays the files from their source; NAFAR keeps no copy. Never an AI voice.
class Reciter {
  const Reciter({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.riwaya,
    required this.style,
    required this.mode,
    required this.url,
    required this.lowDataUrl,
    required this.source,
  });

  factory Reciter.fromJson(Json j) => Reciter(
        id: jString(j, 'id'),
        name: jString(j, 'name'),
        nameAr: jString(j, 'name_ar'),
        riwaya: jString(j, 'riwaya', 'hafs'),
        style: jString(j, 'style', 'murattal'),
        mode: jString(j, 'mode', 'ayah'),
        url: jString(j, 'url'),
        lowDataUrl: jStringOrNull(j, 'low_data_url'),
        source: jString(j, 'source'),
      );

  final String id;
  final String name;
  final String nameAr;
  final String riwaya;

  /// murattal, mujawwad or muallim (repeat after the teacher).
  final String style;

  /// 'ayah': one file per verse (the text follows the voice); 'surah': one file per surah.
  final String mode;
  final String url;
  final String? lowDataUrl;
  final String source;

  bool get perVerse => mode == 'ayah';

  static String _pad(int n) => n.toString().padLeft(3, '0');

  String _template(bool lowData) => lowData && lowDataUrl != null ? lowDataUrl! : url;

  /// The file of one verse (per-verse reciters only).
  String verseUrl(int surah, int verse, {bool lowData = false}) =>
      _template(lowData).replaceAll('{sss}', _pad(surah)).replaceAll('{aaa}', _pad(verse));

  /// The file of a whole surah (per-surah reciters only).
  String surahUrl(int surah, {bool lowData = false}) => _template(lowData).replaceAll('{sss}', _pad(surah));
}

/// What to play for a surah, in order, and which verse each track is (null: the basmala said
/// before the first verse, or a whole surah).
class RecitationPlaylist {
  const RecitationPlaylist(this.urls, this.verses);

  final List<String> urls;
  final List<int?> verses;

  /// From [startVerse] to the end of the surah. Per-verse Hafs reciters say the basmala first
  /// (verse 1 of Al-Fatiha's file), except for Al-Fatiha, where it is verse 1, and At-Tawba.
  factory RecitationPlaylist.of(Reciter r, int surah, int verseCount, {int startVerse = 1, bool lowData = false}) {
    if (!r.perVerse) {
      return RecitationPlaylist(<String>[r.surahUrl(surah, lowData: lowData)], const <int?>[null]);
    }
    final urls = <String>[];
    final verses = <int?>[];
    if (startVerse == 1 && surah != 1 && surah != 9) {
      urls.add(r.verseUrl(1, 1, lowData: lowData));
      verses.add(null);
    }
    for (var v = startVerse; v <= verseCount; v++) {
      urls.add(r.verseUrl(surah, v, lowData: lowData));
      verses.add(v);
    }
    return RecitationPlaylist(urls, verses);
  }
}

/// A verse, by surah and number (Hafs counting).
typedef VerseRef = ({int surah, int verse});

int compareRefs(VerseRef a, VerseRef b) => a.surah != b.surah ? a.surah - b.surah : a.verse - b.verse;

/// Where each of the 604 pages of the Madani mushaf (Hafs) begins.
class MushafIndex {
  const MushafIndex(this.starts, this.langs);

  factory MushafIndex.fromJson(Json j) => MushafIndex(
        <VerseRef>[
          for (final p in (j['starts'] as List<Object?>? ?? const <Object?>[]))
            if (p case [final num s, final num v]) (surah: s.toInt(), verse: v.toInt()),
        ],
        <String>[for (final l in (j['langs'] as List<Object?>? ?? const <Object?>[])) l! as String],
      );

  final List<VerseRef> starts;

  /// Languages with a verified translation of the meanings.
  final List<String> langs;

  int get pages => starts.length;

  /// The page (1..604) on which [ref] is printed.
  int pageOf(VerseRef ref) {
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (compareRefs(starts[mid], ref) <= 0) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo + 1;
  }
}

class PageVerse {
  const PageVerse(
      {required this.surah, required this.number, required this.text, required this.translations, this.transliteration});

  factory PageVerse.fromJson(Json j) => PageVerse(
        surah: jInt(j, 'surah'),
        number: jInt(j, 'number'),
        text: jString(j, 'text'),
        translations: <String, String>{
          for (final e in ((j['translations'] as Map<Object?, Object?>?) ?? const <Object?, Object?>{}).entries)
            e.key! as String: e.value! as String,
        },
        transliteration: jStringOrNull(j, 'transliteration'),
      );

  final int surah;
  final int number;

  /// Verified Uthmani text (Hafs). Never generated.
  final String text;

  /// lang -> verified translation of the meaning.
  final Map<String, String> translations;

  /// The verse in Latin letters (Tanzil). Null in data saved before it existed.
  final String? transliteration;

  VerseRef get ref => (surah: surah, verse: number);
}

class PageSurah {
  const PageSurah({
    required this.number,
    required this.nameAr,
    required this.nameTranslit,
    required this.ayahs,
    required this.starts,
    required this.basmala,
  });

  factory PageSurah.fromJson(Json j) => PageSurah(
        number: jInt(j, 'number'),
        nameAr: jString(j, 'name_ar'),
        nameTranslit: jString(j, 'name_translit'),
        ayahs: jInt(j, 'ayahs'),
        starts: j['starts'] == true,
        basmala: jStringOrNull(j, 'basmala'),
      );

  final int number;
  final String nameAr;
  final String nameTranslit;
  final int ayahs;

  /// The surah begins on this page: its title (and basmala) is printed before its first verse.
  final bool starts;
  final String? basmala;
}

/// One page of the mushaf.
class MushafPage {
  const MushafPage({required this.page, required this.juz, required this.surahs, required this.verses,
      required this.source});

  factory MushafPage.fromJson(Json j) => MushafPage(
        page: jInt(j, 'page'),
        juz: jInt(j, 'juz'),
        surahs: asJsonList(j['surahs']).map(PageSurah.fromJson).toList(),
        verses: asJsonList(j['verses']).map(PageVerse.fromJson).toList(),
        source: jString(j, 'source'),
      );

  final int page;
  final int juz;
  final List<PageSurah> surahs;
  final List<PageVerse> verses;
  final String source;

  PageSurah surah(int n) => surahs.firstWhere((s) => s.number == n);
}

/// A human voice reading a translation of the meanings, verse by verse. Never a synthetic voice.
class MeaningVoice {
  const MeaningVoice({required this.lang, required this.name, required this.translation, required this.url,
      required this.source});

  factory MeaningVoice.fromJson(Json j) => MeaningVoice(
        lang: jString(j, 'lang'),
        name: jString(j, 'name'),
        translation: jString(j, 'translation'),
        url: jString(j, 'url'),
        source: jString(j, 'source'),
      );

  final String lang;
  final String name;
  final String translation;
  final String url;
  final String source;

  String verseUrl(VerseRef r) => url
      .replaceAll('{sss}', r.surah.toString().padLeft(3, '0'))
      .replaceAll('{aaa}', r.verse.toString().padLeft(3, '0'));
}
