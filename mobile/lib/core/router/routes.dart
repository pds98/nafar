/// Route paths. Tabs: Accueil (video feed, search, +), Live, Coran, Communauté, Moi.
/// Événements (big events in a hall, requests and tickets) open from Moi.
abstract final class Routes {
  static const splash = '/splash';

  /// Primary sign-in: phone number + SMS code (no e-mail needed).
  static const login = '/login';

  /// Secondary sign-in ("Autres options"): e-mail/phone + password.
  static const passwordLogin = '/login/password';
  static const register = '/register';

  /// "Mot de passe oublié ?" (`extra`: what was typed as e-mail or phone).
  static const forgotPassword = '/login/forgot';

  /// First launch: welcome pages (before sign-in), then "what touches you" (after).
  static const welcome = '/welcome';
  static const interests = '/interests';

  // Tabs
  /// Accueil: the recitation video feed (Nafar Watch).
  static const feed = '/feed';
  static const home = feed;

  /// Publish a recitation video (and "Mes vidéos").
  static const watchPost = '/feed/post';
  static const watchExplore = '/feed/explore';

  /// Talents, open to everyone: people and the videos they filmed.
  static const watchTalents = '/feed/talents';

  /// Search talents, videos and recitals ("comment prier", "Al Badri").
  static const watchSearch = '/feed/search';
  static String watchSearchFor(String q) => '$watchSearch?q=${Uri.encodeQueryComponent(q)}';
  static String watchClip(String id) => '/feed/clips/${Uri.encodeComponent(id)}';
  static String watchCollection(String id, {int start = 0}) =>
      '/feed/collections/${Uri.encodeComponent(id)}${start > 0 ? '?start=$start' : ''}';
  static String watchCreator(String userId) => '/feed/creators/${Uri.encodeComponent(userId)}';

  /// Tours on a map of Senegal.
  static const tours = '/feed/tours';

  /// The bell (notifications in the app) and what to hear about.
  static const notifications = '/notifications';
  static const account = '/me/settings/account';
  static const blocked = '/me/settings/account/blocked';

  /// What is kept and the rules. Also read without an account.
  static const privacy = '/privacy';
  static const notificationSettings = '/me/settings/notifications';

  /// Événements (Grand Théâtre, Arena… with free reservation and live gauge).
  static const events = '/events';

  /// "Communauté" tab: Nafar Connect (rooms, lives in rooms) and nearby centres.
  static const discover = '/discover';

  /// Live: recitals on air and coming up; the big event stage below it.
  static const live = '/live';
  static const mainStage = '/live/stage';
  static const watchNewRecital = '/live/new';
  static const watchNewContest = '/live/contest';
  static String watchRecital(String id) => '/live/r/${Uri.encodeComponent(id)}';
  static String watchRegie(String id) => '${watchRecital(id)}/regie';

  /// "Coran" tab: Nafar Academy (courses, my learning).
  static const quran = '/quran';

  /// Read and listen to the Quran (the 114 surahs, Hafs or Warsh).
  static const mushaf = '/quran/read';
  static String mushafSurah(int surah, String riwaya) => '$mushaf/$surah?riwaya=$riwaya';

  /// The Quran as a 3D book (Madani mushaf, Hafs), optionally open on [page].
  static const quranBook = '/quran/book';
  static String quranBookAt(int page) => '$quranBook?page=$page';

  /// My reading and memorisation progress (kept on the phone).
  static const quranProgress = '/quran/progress';

  /// "Apprendre une sourate": listen, repeat, then recite ("Tiens-moi ma leçon").
  static const memorize = '/quran/memorize';
  static String lesson(int surah, {int? first, int? last}) =>
      '$memorize/$surah${first == null ? '' : '?first=$first&last=${last ?? first}'}';
  static String lessonRecite(int surah, int first, int last) => '$memorize/$surah/recite?first=$first&last=$last';

  /// Surahs and videos kept on the phone for listening without network.
  static const offline = '/quran/offline';

  /// "Apprendre l'islam": pillars, ablutions, prayer, farata and sunna, Mecca guide, prayer
  /// times, Waxtaan talks and the voice assistant.
  static const learn = '/quran/islam';
  /// Beads: count alone, or share dhikr in a private group (the link of a group opens its door).
  static const dhikr = '/quran/islam/dhikr';
  static String dhikrCircle(String id) => '$dhikr/${Uri.encodeComponent(id)}';

  /// Group Quran: the 30 juz shared out between those who hold the link.
  static const khatm = '/quran/islam/khatm';
  static String khatmGroup(String id) => '$khatm/${Uri.encodeComponent(id)}';

  /// Group prayer: a meeting in one place.
  static const prayers = '/quran/islam/prayers';
  static String prayerMeeting(String id) => '$prayers/${Uri.encodeComponent(id)}';
  static const learnTimes = '/quran/islam/times';
  static const learnQibla = '/quran/islam/qibla';
  static const learnWaxtaan = '/quran/islam/waxtaan';
  static const learnAsk = '/quran/islam/ask';
  static String learnTopic(String id) => '$learn/guide/${Uri.encodeComponent(id)}';
  static String learnTopic3d(String id) => '${learnTopic(id)}/3d';
  static const mySpace = '/me';

  // Under "Mon espace"
  static const applications = '/me/applications';
  static const tickets = '/me/tickets';
  static const settings = '/me/settings';

  /// Nafar Talents: auditions, candidates, parental consent.
  static const talents = '/me/talents';
  static const talentsApply = '/me/talents/apply';

  /// Nafar Impact: support daaras (simulated promises), represent a daara.
  static const impact = '/me/impact';
  static const impactMine = '/me/impact/mine';

  /// Entrance control (event staff).
  static const gates = '/me/gates';

  /// Routes reachable without a session.
  static const Set<String> public = <String>{login, passwordLogin, forgotPassword, register, welcome};

  static String ticket(String id) => '$tickets/${Uri.encodeComponent(id)}';
  static String gate(String eventVenueId) =>
      '$gates/${Uri.encodeComponent(eventVenueId)}';
  static String event(String id) => '$events/${Uri.encodeComponent(id)}';
  static String eventLive(String id) => '${event(id)}/live';
  static String connectRoom(String id) =>
      '$discover/rooms/${Uri.encodeComponent(id)}';
  static String connectLive(String roomId, String liveId) =>
      '${connectRoom(roomId)}/lives/${Uri.encodeComponent(liveId)}';
  static String impactNeed(String id) =>
      '$impact/needs/${Uri.encodeComponent(id)}';
  static String impactDaara(String id) =>
      '$impact/daaras/${Uri.encodeComponent(id)}';
  static String academyCourse(String id) =>
      '$quran/courses/${Uri.encodeComponent(id)}';
  static String academyEnrollment(String id) =>
      '$quran/learning/${Uri.encodeComponent(id)}';
}
