import 'dart:math' as math;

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

/// One piece of a guide: a step (or the intro, or the note) with the guide it belongs to.
class GuidePassage {
  const GuidePassage(
      {required this.topicId, required this.topicTitle, required this.title, required this.text, this.heading = ''});

  final String topicId;
  final String topicTitle;
  final String title;
  final String text;

  /// The step's own title (empty for an intro or a note): its words weigh double.
  final String heading;

  /// One line for the assistant on the server: "Guide > step: text".
  String get forModel => '$topicTitle > $title: $text';
}

/// Every passage of the guides in [lang].
List<GuidePassage> guidePassages(String lang) {
  final out = <GuidePassage>[];
  for (final t in learnTopics(lang)) {
    out.add(GuidePassage(topicId: t.id, topicTitle: t.title, title: t.title, text: t.intro));
    for (final s in t.sections) {
      for (final st in s.steps) {
        final title = s.numbered ? st.title : '${s.title} : ${st.title}';
        out.add(GuidePassage(topicId: t.id, topicTitle: t.title, title: title, text: st.text, heading: st.title));
      }
    }
    if (t.note case final note?) {
      out.add(GuidePassage(topicId: t.id, topicTitle: t.title, title: t.title, text: note));
    }
  }
  return <GuidePassage>[for (final p in out) if (p.text.trim().isNotEmpty) p];
}

/// Small words that say nothing about the subject (fr, en, wo), skipped when matching.
const _stopWords = <String>{
  'comment', 'quoi', 'quel', 'quelle', 'quels', 'quelles', 'est', 'les', 'des', 'une', 'pour', 'que', 'qui', 'dans',
  'avec', 'sur', 'par', 'pas', 'faire', 'fait', 'faut', 'peut', 'peux', 'doit', 'dois', 'mon', 'mes', 'son', 'ses',
  'avant', 'apres', 'quand', 'combien', 'pourquoi', 'elle', 'ils', 'nous', 'vous', 'moi', 'toi', 'cette', 'ces',
  'the', 'what', 'how', 'when', 'why', 'which', 'does', 'and', 'for', 'with', 'can', 'should', 'must', 'are', 'you',
  'naka', 'lan', 'nan', 'ndax', 'ana', 'dafa', 'dama', 'mooy', 'ngir', 'ak', 'ci', 'bi', 'yi', 'li', 'la', 'le',
  'fois', 'times', 'yoon',
};

Set<String> _terms(String s) => normalizeQuery(s)
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((w) => w.length >= 3 && !_stopWords.contains(w))
    .map((w) => w.length > 6 ? w.substring(0, 6) : w) // rough stem: priere/prieres, ablution/ablutions
    .toSet();

/// The passages of the guides that best answer [question], best first. Rare words weigh more than
/// common ones (a word found in few passages says more), a word in a step's title counts double, and
/// the guide that the keywords point to gets a small bonus.
List<GuidePassage> searchGuides(String lang, String question, {int limit = 4}) {
  final q = _terms(question);
  if (q.isEmpty) return const <GuidePassage>[];
  final places = matchLearnPlaces(question);
  final all = guidePassages(lang);
  final indexed = <(GuidePassage, Set<String>, Set<String>)>[
    for (final p in all) (p, _terms(p.heading), _terms('${p.title} ${p.text}')),
  ];
  double idf(String w) {
    final df = indexed.where((e) => e.$2.contains(w) || e.$3.contains(w)).length;
    return df == 0 ? 0 : math.log(1 + all.length / df);
  }

  final weights = <String, double>{for (final w in q) w: idf(w)};
  final scored = <(GuidePassage, double)>[];
  for (final (p, title, body) in indexed) {
    var score = 0.0;
    for (final w in q) {
      if (title.contains(w)) {
        score += 2 * weights[w]!;
      } else if (body.contains(w)) {
        score += weights[w]!;
      }
    }
    if (score == 0) continue;
    final rank = places.indexOf(p.topicId);
    if (rank >= 0) score += 1.0 - rank * 0.3;
    scored.add((p, score));
  }
  scored.sort((a, b) => b.$2.compareTo(a.$2));
  return <GuidePassage>[for (final s in scored.take(limit)) s.$1];
}

/// The guides to open for a question: those of the best passages first, then the keyword matches.
List<String> placesFor(String lang, String question, List<GuidePassage> passages) {
  final out = <String>[];
  for (final id in <String>[...passages.map((p) => p.topicId), ...matchLearnPlaces(question)]) {
    if (!out.contains(id)) out.add(id);
  }
  return out.take(3).toList();
}
