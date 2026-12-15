/// Compile-time configuration.
///
/// Pass values with `--dart-define`, e.g.
/// `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000`.
class AppConfig {
  const AppConfig._();

  /// Base URL of the NAFAR FastAPI backend (no trailing slash).
  ///
  /// Default targets the Android emulator's alias for the host machine.
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  /// Expected NAFAR ticket key id: first 16 hex characters of the SHA-256 of
  /// the raw Ed25519 public key (`key_id` of `GET /tickets/signing-key`). The
  /// app recomputes it from the key it receives. Release builds must set it
  /// (entrance control refuses to start otherwise); in development the first
  /// key seen is pinned.
  static const String ticketKeyId = String.fromEnvironment('TICKET_KEY_ID');

  /// Public address of the web app, used in shared links (empty: links are left out on phones;
  /// in the browser the current address is used).
  static const String publicAppUrl = String.fromEnvironment('PUBLIC_APP_URL');

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);
}
