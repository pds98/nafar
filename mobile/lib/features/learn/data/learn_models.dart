/// Content of "Apprendre l'islam": short, clear guides written for the app
/// (Maliki school, the most followed in Senegal). No Quranic text is written
/// here: where a surah is recited, a button opens the Quran reader instead.
library;

/// What a step's button does.
enum LearnAction {
  /// Open Al-Fatiha in the Quran reader.
  fatiha,

  /// Open the rules (farata and sunna) page.
  farata,

  /// Open the prayer times page.
  times,

  /// Open the ablutions guide.
  wudu,

  /// Open the page of what is said in prayer (tashahhud, salat on the Prophet, dhikr).
  duas,
}

class LearnStep {
  const LearnStep(this.title, this.text, {this.arabic, this.action});

  final String title;
  final String text;

  /// A spoken formula (not Quranic text), in Arabic letters with its transliteration in [text].
  final String? arabic;
  final LearnAction? action;
}

class LearnSection {
  const LearnSection(this.title, this.steps, {this.numbered = true});

  final String title;
  final List<LearnStep> steps;
  final bool numbered;
}

class LearnTopic {
  const LearnTopic({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.intro,
    required this.sections,
    this.note,
  });

  final String id;
  final String title;
  final String subtitle;
  final String intro;
  final List<LearnSection> sections;
  final String? note;
}

/// Topic ids, in menu order. `times`, `waxtaan` and `assistant` have their own screens.
abstract final class LearnIds {
  static const pillars = 'pillars';
  static const faith = 'faith';
  static const wudu = 'wudu';
  static const salat = 'salat';
  static const farata = 'farata';
  static const duas = 'duas';
  static const times = 'times';
  static const makkah = 'makkah';
  static const waxtaan = 'waxtaan';
  static const assistant = 'assistant';

  /// Topics with a text guide (see learn_content.dart).
  static const guides = <String>[pillars, faith, wudu, salat, duas, farata, makkah];
}

/// Formulas said aloud during prayer (dhikr, not Quranic text).
abstract final class Formula {
  static const shahada = 'أَشْهَدُ أَنْ لَا إِلَٰهَ إِلَّا ٱللَّٰهُ، وَأَشْهَدُ أَنَّ مُحَمَّدًا رَسُولُ ٱللَّٰهِ';
  static const takbir = 'ٱللَّٰهُ أَكْبَرُ';
  static const ruku = 'سُبْحَانَ رَبِّيَ ٱلْعَظِيمِ';
  static const rise = 'سَمِعَ ٱللَّٰهُ لِمَنْ حَمِدَهُ · رَبَّنَا وَلَكَ ٱلْحَمْدُ';
  static const sujud = 'سُبْحَانَ رَبِّيَ ٱلْأَعْلَىٰ';
  static const salam = 'ٱلسَّلَامُ عَلَيْكُمْ';
  static const bismillah = 'بِسْمِ ٱللَّٰهِ';
  static const talbiya = 'لَبَّيْكَ ٱللَّٰهُمَّ لَبَّيْكَ';

  /// Tashahhud of Umar, as taught in the Maliki school (Muwatta, Risala of Ibn Abi Zayd).
  static const tashahhud = 'ٱلتَّحِيَّاتُ لِلَّٰهِ، ٱلزَّاكِيَاتُ لِلَّٰهِ، ٱلطَّيِّبَاتُ ٱلصَّلَوَاتُ لِلَّٰهِ، '
      'ٱلسَّلَامُ عَلَيْكَ أَيُّهَا ٱلنَّبِيُّ وَرَحْمَةُ ٱللَّٰهِ وَبَرَكَاتُهُ، '
      'ٱلسَّلَامُ عَلَيْنَا وَعَلَىٰ عِبَادِ ٱللَّٰهِ ٱلصَّالِحِينَ، '
      'أَشْهَدُ أَنْ لَا إِلَٰهَ إِلَّا ٱللَّٰهُ وَحْدَهُ لَا شَرِيكَ لَهُ، وَأَشْهَدُ أَنَّ مُحَمَّدًا عَبْدُهُ وَرَسُولُهُ';

  /// The prayer on the Prophet (salat ibrahimiyya, Muwatta wording).
  static const salawat = 'ٱللَّٰهُمَّ صَلِّ عَلَىٰ مُحَمَّدٍ وَعَلَىٰ آلِ مُحَمَّدٍ، كَمَا صَلَّيْتَ عَلَىٰ إِبْرَاهِيمَ وَعَلَىٰ آلِ إِبْرَاهِيمَ، '
      'وَبَارِكْ عَلَىٰ مُحَمَّدٍ وَعَلَىٰ آلِ مُحَمَّدٍ، كَمَا بَارَكْتَ عَلَىٰ إِبْرَاهِيمَ وَعَلَىٰ آلِ إِبْرَاهِيمَ، '
      'فِي ٱلْعَالَمِينَ إِنَّكَ حَمِيدٌ مَجِيدٌ';

  /// Seeking refuge before the salam (hadith in Muslim).
  static const refuge = 'ٱللَّٰهُمَّ إِنِّي أَعُوذُ بِكَ مِنْ عَذَابِ جَهَنَّمَ، وَمِنْ عَذَابِ ٱلْقَبْرِ، '
      'وَمِنْ فِتْنَةِ ٱلْمَحْيَا وَٱلْمَمَاتِ، وَمِنْ شَرِّ فِتْنَةِ ٱلْمَسِيحِ ٱلدَّجَّالِ';

  static const istighfar = 'أَسْتَغْفِرُ ٱللَّٰهَ';
  static const tahlil = 'لَا إِلَٰهَ إِلَّا ٱللَّٰهُ';
  static const salli = 'ٱللَّٰهُمَّ صَلِّ عَلَىٰ مُحَمَّدٍ';
  static const subhanallah = 'سُبْحَانَ ٱللَّٰهِ';
  static const alhamdulillah = 'ٱلْحَمْدُ لِلَّٰهِ';
}
