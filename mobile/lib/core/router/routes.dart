/// Route paths. Tabs follow the prototype: Accueil, Communauté, Live, Coran,
/// Mon espace.
abstract final class Routes {
  static const splash = '/splash';

  /// Primary sign-in: phone number + SMS code (no e-mail needed).
  static const login = '/login';

  /// Secondary sign-in ("Autres options"): e-mail/phone + password.
  static const passwordLogin = '/login/password';
  static const register = '/register';

  // Tabs
  static const events = '/events'; // Accueil (home)
  static const home = events;

  /// "Communauté" tab: Nafar Connect (rooms, lives in rooms) and nearby centres.
  static const discover = '/discover';
  static const live = '/live';

  /// "Coran" tab: Nafar Academy (courses, my learning).
  static const quran = '/quran';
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
  static const Set<String> public = <String>{login, passwordLogin, register};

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
