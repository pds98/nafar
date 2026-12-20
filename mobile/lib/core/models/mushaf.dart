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
