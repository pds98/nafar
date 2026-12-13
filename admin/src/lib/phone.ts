/**
 * Phone helpers for OTP sign-in — same rules as the mobile app
 * (mobile/lib/features/auth/domain/phone.dart). The backend requires E.164:
 * "+" then 8 to 15 digits.
 */

export const DEFAULT_COUNTRY_CODE = "+221"; // Senegal

const SEPARATORS = /[\s\-.()/ ]/g;
const E164 = /^\+[0-9]{8,15}$/;

/** Known national significant number lengths (others: generic E.164 check). */
const NATIONAL_LENGTHS: Record<string, number> = { "221": 9 };

/** `+221`, `221`, `00221` → `221`; `null` if not 1–3 digits. */
export function normalizeCountryCode(input: string): string | null {
  let cc = input.replace(SEPARATORS, "");
  if (cc.startsWith("+")) cc = cc.slice(1);
  else if (cc.startsWith("00")) cc = cc.slice(2);
  return /^[1-9][0-9]{0,2}$/.test(cc) ? cc : null;
}

/** Builds an E.164 number, or `null` when invalid. */
export function normalizePhone(countryCode: string, input: string): string | null {
  let raw = input.replace(SEPARATORS, "");
  if (!raw) return null;
  let candidate: string;
  if (raw.startsWith("+")) {
    candidate = raw;
  } else if (raw.startsWith("00")) {
    candidate = `+${raw.slice(2)}`;
  } else {
    const cc = normalizeCountryCode(countryCode);
    if (!cc || !/^[0-9]+$/.test(raw)) return null;
    const expected = NATIONAL_LENGTHS[cc] as number | undefined;
    const alreadyPrefixed =
      raw.startsWith(cc) && (expected !== undefined ? raw.length === cc.length + expected : raw.length >= cc.length + 8);
    if (alreadyPrefixed) {
      candidate = `+${raw}`;
    } else {
      if (raw.startsWith("0")) raw = raw.slice(1);
      candidate = `+${cc}${raw}`;
    }
  }
  if (!E164.test(candidate)) return null;
  for (const [cc, len] of Object.entries(NATIONAL_LENGTHS)) {
    if (candidate.startsWith(`+${cc}`) && candidate.length !== 1 + cc.length + len) return null;
  }
  return candidate;
}

/** `+221771234567` → `+221 77 123 45 67`; other formats unchanged. */
export function formatPhone(e164: string): string {
  if (e164.startsWith("+221") && e164.length === 13) {
    const n = e164.slice(4);
    return `+221 ${n.slice(0, 2)} ${n.slice(2, 5)} ${n.slice(5, 7)} ${n.slice(7)}`;
  }
  return e164;
}
