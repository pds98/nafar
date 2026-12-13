/// Route paths. Tabs follow the prototype: Accueil, Découvrir, Live, Coran,
/// Mon espace.
abstract final class Routes {
  static const splash = '/splash';
  static const login = '/login';
  static const register = '/register';

  // Tabs
  static const events = '/events'; // Accueil (home)
  static const home = events;
  static const discover = '/discover';
  static const live = '/live';
  static const quran = '/quran';
  static const mySpace = '/me';

  // Under "Mon espace"
  static const applications = '/me/applications';
  static const tickets = '/me/tickets';
  static const settings = '/me/settings';

  static String ticket(String id) => '$tickets/${Uri.encodeComponent(id)}';
  static String event(String id) => '$events/${Uri.encodeComponent(id)}';
  static String eventLive(String id) => '${event(id)}/live';
}
