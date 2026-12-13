import 'package:uuid/uuid.dart';

/// Generates `Idempotency-Key` header values.
///
/// Generate ONE key per user intent (e.g. when the "apply" sheet opens or when
/// the user taps "confirm") and reuse it for every retry of that same intent,
/// so the backend can safely de-duplicate network retries.
abstract final class IdempotencyKeys {
  static const headerName = 'Idempotency-Key';
  static const Uuid _uuid = Uuid();

  static String generate() => _uuid.v4();
}
