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

  /// Expected NAFAR ticket key (`key_id` of `GET /tickets/signing-key`).
  /// Release builds set it, so a gate never trusts a key fetched at first
  /// use; empty in development, where the first key seen is pinned.
  static const String ticketKeyId = String.fromEnvironment('TICKET_KEY_ID');

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);
}
