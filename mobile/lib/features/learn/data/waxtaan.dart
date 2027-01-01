/// Waxtaan: religious talks already public on YouTube. NAFAR keeps no copy: each entry opens the
/// public videos on YouTube (a search, so the list stays up to date without us picking videos).
class WaxtaanSpeaker {
  const WaxtaanSpeaker(this.name, this.query, {this.subtitle});

  final String name;
  final String query;

  /// Short line under the name, already in the speaker's usual languages.
  final String? subtitle;

  Uri get url => youtubeSearch(query);
}

Uri youtubeSearch(String query) =>
    Uri.https('www.youtube.com', '/results', <String, String>{'search_query': query});

const waxtaanSpeakers = <WaxtaanSpeaker>[
  WaxtaanSpeaker('Serigne Sam Mbaye', 'Serigne Sam Mbaye waxtaan', subtitle: 'Wolof'),
  WaxtaanSpeaker('Oustaz Alioune Sall', 'Oustaz Alioune Sall', subtitle: 'Wolof'),
  WaxtaanSpeaker('Oustaz Oumar Sall', 'Oustaz Oumar Sall', subtitle: 'Wolof'),
  WaxtaanSpeaker('Oustaz Hady Niass', 'Oustaz Hady Niass', subtitle: 'Wolof · Français'),
];

/// Themes: a search across all speakers. The Wolof name first, then the reader's language.
typedef WaxtaanTheme = ({String wo, String fr, String en, String ar, String query});

const waxtaanThemes = <WaxtaanTheme>[
  (wo: 'Julli', fr: 'La prière', en: 'Prayer', ar: 'الصلاة', query: 'waxtaan julli wolof'),
  (wo: 'Jàpp', fr: 'Les ablutions', en: 'Ablutions', ar: 'الوضوء', query: 'jàpp wolof oustaz'),
  (wo: 'Koor', fr: 'Ramadan', en: 'Ramadan', ar: 'رمضان', query: 'waxtaan koor ramadan wolof'),
  (wo: 'Tafsir', fr: 'Le sens du Coran', en: 'Meaning of the Quran', ar: 'التفسير', query: 'tafsir wolof'),
  (wo: 'Séy', fr: 'Le mariage', en: 'Marriage', ar: 'الزواج', query: 'waxtaan séy wolof oustaz'),
  (wo: 'Aj', fr: 'Le Hajj', en: 'Hajj', ar: 'الحج', query: 'waxtaan aj makka wolof'),
];

String waxtaanThemeLabel(WaxtaanTheme t, String lang) => switch (lang) {
      'wo' => t.wo,
      'en' => '${t.wo} · ${t.en}',
      'ar' => t.ar,
      _ => '${t.wo} · ${t.fr}',
    };
