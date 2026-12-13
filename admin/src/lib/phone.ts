/**
 * Phone helpers for OTP sign-in — same rules as the mobile app
 * (mobile/lib/features/auth/domain/phone.dart). The backend requires E.164:
 * "+" then 8 to 15 digits.
 */

export const DEFAULT_COUNTRY_CODE = "+221"; // Senegal

const SEPARATORS = /[\s\-.()/ ]/g;
const E164 = /^\+[0-9]{8,15}$/;
const NANP = /^\+1[2-9][0-9]{2}[2-9][0-9]{6}$/;

/** Known national significant number lengths (others: generic E.164 check). */
const NATIONAL_LENGTHS: Record<string, number> = { "221": 9, "1": 10 };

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
  // Canada / US: area code and exchange never start with 0 or 1.
  if (candidate.startsWith("+1") && !NANP.test(candidate)) return null;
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

/** Countries in the sign-in picker (same list as the mobile app). Any other code can be typed. */
export const PHONE_COUNTRIES: ReadonlyArray<{ iso: string; dial: string; name: string }> = [
  { iso: "SN", dial: "+221", name: "Sénégal" },
  { iso: "CA", dial: "+1", name: "Canada" },
  { iso: "US", dial: "+1", name: "United States" },
  { iso: "FR", dial: "+33", name: "France" },
  { iso: "IT", dial: "+39", name: "Italia" },
  { iso: "ES", dial: "+34", name: "España" },
  { iso: "BE", dial: "+32", name: "Belgique" },
  { iso: "CH", dial: "+41", name: "Suisse" },
  { iso: "DE", dial: "+49", name: "Deutschland" },
  { iso: "GB", dial: "+44", name: "United Kingdom" },
  { iso: "PT", dial: "+351", name: "Portugal" },
  { iso: "GM", dial: "+220", name: "The Gambia" },
  { iso: "MR", dial: "+222", name: "Mauritanie" },
  { iso: "ML", dial: "+223", name: "Mali" },
  { iso: "GN", dial: "+224", name: "Guinée" },
  { iso: "GW", dial: "+245", name: "Guiné-Bissau" },
  { iso: "CI", dial: "+225", name: "Côte d'Ivoire" },
  { iso: "BF", dial: "+226", name: "Burkina Faso" },
  { iso: "NE", dial: "+227", name: "Niger" },
  { iso: "CV", dial: "+238", name: "Cabo Verde" },
  { iso: "NG", dial: "+234", name: "Nigeria" },
  { iso: "GH", dial: "+233", name: "Ghana" },
  { iso: "CM", dial: "+237", name: "Cameroun" },
  { iso: "GA", dial: "+241", name: "Gabon" },
  { iso: "CG", dial: "+242", name: "Congo" },
  { iso: "CD", dial: "+243", name: "RD Congo" },
  { iso: "MA", dial: "+212", name: "Maroc" },
  { iso: "DZ", dial: "+213", name: "Algérie" },
  { iso: "TN", dial: "+216", name: "Tunisie" },
  { iso: "EG", dial: "+20", name: "Égypte" },
  { iso: "SA", dial: "+966", name: "Arabie saoudite" },
  { iso: "AE", dial: "+971", name: "Émirats arabes unis" },
  { iso: "QA", dial: "+974", name: "Qatar" },
  { iso: "TR", dial: "+90", name: "Türkiye" },
  { iso: "CN", dial: "+86", name: "Chine" },
];

/** Flag emoji from an ISO 3166-1 alpha-2 code. */
export function flagOf(iso: string): string {
  return String.fromCodePoint(...[...iso.toUpperCase()].map((c) => 0x1f1e6 + c.charCodeAt(0) - 65));
}
