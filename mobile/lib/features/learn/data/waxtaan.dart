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

/// Themes: a search across all speakers.
const waxtaanThemes = <(String, String)>[
  ('Julli · La prière', 'waxtaan julli wolof'),
  ('Jàpp · Les ablutions', 'jàpp wolof oustaz'),
  ('Koor · Ramadan', 'waxtaan koor ramadan wolof'),
  ('Tafsir wolof', 'tafsir wolof'),
  ('Séy · Le mariage', 'waxtaan séy wolof oustaz'),
  ('Aj · Le Hajj', 'waxtaan aj makka wolof'),
];
