/// Phone-number helpers for OTP sign-in (pure Dart, unit-tested).
///
/// The backend (`OtpRequestIn` / `OtpVerifyIn` in backend/openapi.json)
/// requires E.164: a leading `+` then 8 to 15 digits.
library;

/// Default country calling code: Senegal.
const String defaultCountryCode = '+221';

final RegExp _e164 = RegExp(r'^\+[0-9]{8,15}$');
final RegExp _nanp = RegExp(r'^\+1[2-9][0-9]{2}[2-9][0-9]{6}$');
final RegExp _separators = RegExp(r'[\s\-.()/ ]');

/// National significant number lengths we know for sure. Other countries
/// only get the generic E.164 length check.
const Map<String, int> _nationalLengths = <String, int>{
  '221': 9, // Senegal: 7X XXX XX XX (mobile), 33 XXX XX XX (fixed)
  '1': 10, // Canada, United States (NANP): NXX NXX XXXX
};

/// Digits of a country calling code (`+221`, `221`, `00221` → `221`), or
/// `null` when it is not 1 to 3 digits.
String? normalizeCountryCode(String input) {
  var cc = input.replaceAll(_separators, '');
  if (cc.startsWith('+')) {
    cc = cc.substring(1);
  } else if (cc.startsWith('00')) {
    cc = cc.substring(2);
  }
  if (!RegExp(r'^[1-9][0-9]{0,2}$').hasMatch(cc)) return null;
  return cc;
}

/// Builds an E.164 number from a country code and what the user typed.
///
/// Accepts spaces, dashes, dots and parentheses. A number typed with its own
/// `+` or `00` international prefix ignores [countryCode]. A number that
/// already starts with the country code (e.g. `221 77 123 45 67`) is not
/// prefixed twice, and a single national trunk `0` is dropped
/// (`06 12 34 56 78` with `+33`). Returns `null` when the result is not a
/// valid E.164 number.
String? normalizePhone(String countryCode, String input) {
  var raw = input.replaceAll(_separators, '');
  if (raw.isEmpty) return null;

  String candidate;
  if (raw.startsWith('+')) {
    candidate = raw;
  } else if (raw.startsWith('00')) {
    candidate = '+${raw.substring(2)}';
  } else {
    final cc = normalizeCountryCode(countryCode);
    if (cc == null) return null;
    if (!RegExp(r'^[0-9]+$').hasMatch(raw)) return null;
    final expected = _nationalLengths[cc];
    final alreadyPrefixed = raw.startsWith(cc) &&
        (expected != null
            ? raw.length == cc.length + expected
            : raw.length >= cc.length + 8);
    if (alreadyPrefixed) {
      candidate = '+$raw';
    } else {
      if (raw.startsWith('0')) raw = raw.substring(1);
      candidate = '+$cc$raw';
    }
  }

  if (!_e164.hasMatch(candidate)) return null;
  // Canada / US: area code and exchange never start with 0 or 1.
  if (candidate.startsWith('+1') && !_nanp.hasMatch(candidate)) return null;
  for (final entry in _nationalLengths.entries) {
    if (candidate.startsWith('+${entry.key}') &&
        candidate.length != 1 + entry.key.length + entry.value) {
      return null;
    }
  }
  return candidate;
}

/// Human-friendly rendering of an E.164 number (`+221771234567` →
/// `+221 77 123 45 67`). Unknown formats are returned unchanged.
String formatPhoneForDisplay(String e164) {
  if (e164.startsWith('+221') && e164.length == 13) {
    final n = e164.substring(4);
    return '+221 ${n.substring(0, 2)} ${n.substring(2, 5)} '
        '${n.substring(5, 7)} ${n.substring(7)}';
  }
  return e164;
}

/// `true` when [code] is exactly six ASCII digits.
bool isValidOtpCode(String code) => RegExp(r'^[0-9]{6}$').hasMatch(code);
