import 'content_ar.dart';
import 'content_en.dart';
import 'content_fr.dart';
import 'content_wo.dart';
import 'learn_models.dart';

export 'learn_models.dart';

/// The guides in [lang] (fr, en, ar, wo); French when the language has none.
List<LearnTopic> learnTopics(String lang) => switch (lang) {
      'en' => learnEn,
      'ar' => learnAr,
      'wo' => learnWo,
      _ => learnFr,
    };

LearnTopic? learnTopic(String lang, String id) {
  for (final t in learnTopics(lang)) {
    if (t.id == id) return t;
  }
  return null;
}

/// Offline assistant: words (any of the app's languages) that point to each place of the app.
/// Lower case, without accents.
const learnKeywords = <String, List<String>>{
  LearnIds.wudu: <String>['ablution', 'woudou', 'wudu', 'japp', 'jappu', 'purif', 'ghusl', 'tayammum', 'وضوء', 'توضأ', 'أتوضأ',
      'غسل', 'تيمم', 'lave', 'laver', 'wash'],
  LearnIds.salat: <String>['prier', 'priere', 'pray', 'prayer', 'julli', 'salat', 'rakka', 'raka', 'rukuu', 'sujud',
      'sujjoot', 'tashahhud', 'صلا', 'أصلي', 'ركعة', 'subh', 'suba', 'tisbaar', 'takkusaan', 'timis', 'gee',
      'maghrib', 'isha', 'dhuhr', 'asr', 'fajr'],
  LearnIds.duas: <String>['invocation', 'douaa', 'doua', 'dua', 'tahiyyat', 'tashahud', 'tachahoud', 'dhikr', 'zikr',
      'tasbih', 'salawat', 'nyaan', 'ñaan', 'what to say', 'دعاء', 'أذكار', 'الأذكار', 'التشهد', 'تسبيح'],
  LearnIds.times: <String>['heure', 'horaire', 'time', 'quand', 'when', 'waxtu', 'kañ', 'kan', 'وقت', 'مواقيت', 'متى'],
  LearnIds.pillars: <String>['pilier', 'pillar', 'kenu', 'ponk', 'base', 'zakat', 'asaka', 'aumone', 'shahada', 'seede',
      'jeune', 'ramadan', 'koor', 'woor', 'fast', 'أركان', 'ركن', 'الزكاة', 'صوم', 'رمضان'],
  LearnIds.faith: <String>['foi', 'faith', 'iman', 'ngem', 'croire', 'believe', 'ange', 'angel', 'malaaka', 'destin',
      'qadar', 'إيمان', 'الإيمان', 'القدر'],
  LearnIds.farata: <String>['farata', 'fard', 'sunna', 'sunnah', 'obligat', 'recommand', 'oubli', 'sahw', 'فرض',
      'فرائض', 'سنة', 'سنن', 'سهو'],
  LearnIds.makkah: <String>['mecque', 'mecca', 'makka', 'makkah', 'hajj', 'haj', 'omra', 'umra', 'umrah', 'pelerin',
      'pilgrim', 'kaaba', 'medine', 'madiina', 'ihram', 'tawaf', 'aj', 'مكة', 'حج', 'الحج', 'عمرة', 'العمرة'],
  LearnIds.waxtaan: <String>['waxtaan', 'causerie', 'conference', 'talk', 'lecture', 'serigne', 'sam mbaye', 'alioune',
      'oumar sall', 'hady', 'niass', 'oustaz', 'video', 'محاضرة', 'درس'],
  'quran': <String>['coran', 'quran', 'koran', 'sourate', 'surah', 'sura', 'verset', 'verse', 'ayah', 'fatiha',
      'alxuraan', 'saar', 'قرآن', 'القرآن', 'سورة', 'آية', 'الفاتحة', 'tafsir'],
  'academy': <String>['cours', 'course', 'class', 'oustaz', 'maitre', 'teacher', 'jang', 'apprendre a lire', 'daara'],
  'live': <String>['direct', 'live', 'en ligne'],
  'events': <String>['evenement', 'event', 'billet', 'ticket', 'reservation', 'arena', 'theatre'],
};

String normalizeQuery(String s) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyy';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : (ch == 'ë' ? 'e' : ch));
  }
  // Arabic: drop diacritics (tashkeel).
  return b.toString().replaceAll(RegExp('[\u064B-\u0652\u0670]'), '');
}

/// The places that best match a free question, best first (at most three).
List<String> matchLearnPlaces(String question) {
  final q = normalizeQuery(question);
  final words = q.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.isNotEmpty).toSet();
  final scores = <String, int>{};
  learnKeywords.forEach((place, keys) {
    var score = 0;
    for (final k in keys) {
      final key = normalizeQuery(k);
      // Arabic words take prefixes (الـ، لـ، بـ): match inside the word.
      final arabic = RegExp('[\u0600-\u06FF]').hasMatch(key);
      final hit = key.contains(' ')
          ? q.contains(key)
          : words.any((w) => arabic ? w.contains(key) : (key.length <= 3 ? w == key : w.startsWith(key)));
      if (hit) {
        score++;
      }
    }
    if (score > 0) scores[place] = score;
  });
  final order = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
  return order.take(3).toList();
}
