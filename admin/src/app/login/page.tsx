"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState, type FormEvent } from "react";
import { useAuth } from "@/lib/auth";
import { ApiError, api, type Language, type OtpRequestOut } from "@/lib/api";
import {
  DEFAULT_COUNTRY_CODE,
  flagOf,
  formatPhone,
  normalizeCountryCode,
  normalizePhone,
  PHONE_COUNTRIES,
} from "@/lib/phone";
import { ErrorAlert } from "@/components/ErrorAlert";
import { SimBadge } from "@/components/SimBadge";
import { Turnstile } from "@/components/Turnstile";

type Method = "password" | "otp";

const RESEND_DELAY_S = 60;

const LANGUAGES: { value: Language; label: string }[] = [
  { value: "fr", label: "Français" },
  { value: "wo", label: "Wolof" },
  { value: "en", label: "English" },
  { value: "ar", label: "العربية" },
];

export default function LoginPage() {
  const [method, setMethod] = useState<Method>("password");

  return (
    <div className="login-wrap">
      <div className="card">
        <h1>NAFAR — Administration</h1>
        <p className="muted small">Connexion réservée aux organisateurs et responsables de lieux.</p>
        <div className="row" role="tablist" aria-label="Méthode de connexion" style={{ margin: "var(--nf-space-3) 0" }}>
          <button
            type="button"
            role="tab"
            aria-selected={method === "password"}
            className={method === "password" ? "" : "secondary"}
            onClick={() => setMethod("password")}
          >
            Mot de passe
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={method === "otp"}
            className={method === "otp" ? "" : "secondary"}
            onClick={() => setMethod("otp")}
          >
            Code par SMS
          </button>
        </div>
        {method === "password" ? <PasswordForm /> : <OtpForm />}
      </div>
    </div>
  );
}

function PasswordForm() {
  const { login } = useAuth();
  const router = useRouter();
  const [identifier, setIdentifier] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await login(identifier.trim(), password);
      router.replace("/events");
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <ErrorAlert error={error} />
      <form className="stack" onSubmit={onSubmit}>
        <label>
          Téléphone ou e-mail
          <input
            autoComplete="username"
            value={identifier}
            onChange={(e) => setIdentifier(e.target.value)}
            required
            placeholder="+221 7X XXX XX XX ou nom@exemple.sn"
          />
        </label>
        <label>
          Mot de passe
          <input
            type="password"
            autoComplete="current-password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            required
          />
        </label>
        <button type="submit" disabled={busy}>
          {busy ? "Connexion…" : "Se connecter"}
        </button>
        <p className="muted small">
          Mot de passe oublié ? Ouvrez l&apos;application NAFAR, « E-mail et mot de passe », puis « Mot de passe oublié ? ».
          C&apos;est le même compte.
        </p>
      </form>
    </>
  );
}

/**
 * Phone + SMS code: 1) request a code, 2) enter it. A phone with no account
 * gets `full_name_required`: ask for a name and resubmit the SAME code (the
 * backend does not consume it in that case).
 */
function OtpForm() {
  const { loginWithOtp } = useAuth();
  const router = useRouter();
  const [countryCode, setCountryCode] = useState(DEFAULT_COUNTRY_CODE);
  const [country, setCountry] = useState("SN");
  const [number, setNumber] = useState("");
  const [phone, setPhone] = useState<string | null>(null);
  const [challenge, setChallenge] = useState<OtpRequestOut | null>(null);
  const [code, setCode] = useState("");
  const [needsName, setNeedsName] = useState(false);
  const [fullName, setFullName] = useState("");
  const [language, setLanguage] = useState<Language>("fr");
  const [resendLeft, setResendLeft] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [info, setInfo] = useState<string | null>(null);

  // Bot check before each SMS when the server asks for it (one fresh token per request).
  const [captchaKey, setCaptchaKey] = useState<string | null>(null);
  const [captchaToken, setCaptchaToken] = useState<string | null>(null);
  const [captchaRound, setCaptchaRound] = useState(0);
  useEffect(() => {
    api
      .publicConfig()
      .then((c) => setCaptchaKey(c.captcha_required ? c.captcha_site_key : null))
      .catch(() => setCaptchaKey(null));
  }, []);

  useEffect(() => {
    if (resendLeft <= 0) return;
    const t = window.setTimeout(() => setResendLeft((s) => Math.max(0, s - 1)), 1000);
    return () => window.clearTimeout(t);
  }, [resendLeft]);

  async function requestCode(target: string, resend: boolean) {
    setBusy(true);
    setError(null);
    setInfo(null);
    try {
      const out = await api.requestOtp(target, language, captchaToken);
      setPhone(target);
      setChallenge(out);
      setResendLeft(RESEND_DELAY_S);
      if (resend) {
        setInfo("Un nouveau code a été envoyé.");
      } else {
        setCode("");
        setNeedsName(false);
      }
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
      if (captchaKey) {
        setCaptchaToken(null); // used up: show a new check for the next request
        setCaptchaRound((n) => n + 1);
      }
    }
  }

  const captchaPending = Boolean(captchaKey) && !captchaToken;
  const captcha = captchaKey ? (
    <Turnstile key={captchaRound} siteKey={captchaKey} onToken={setCaptchaToken} />
  ) : null;

  function onRequest(e: FormEvent) {
    e.preventDefault();
    const target = normalizePhone(countryCode, number);
    if (!normalizeCountryCode(countryCode) || !target) {
      setError(new Error("Numéro invalide. Vérifiez l'indicatif et le numéro."));
      return;
    }
    void requestCode(target, false);
  }

  async function onVerify(e: FormEvent) {
    e.preventDefault();
    if (!phone) return;
    if (!/^[0-9]{6}$/.test(code.trim())) {
      setError(new Error("Saisissez les 6 chiffres du code."));
      return;
    }
    if (needsName && fullName.trim().length < 2) {
      setError(new Error("Indiquez un nom complet (2 caractères minimum)."));
      return;
    }
    setBusy(true);
    setError(null);
    setInfo(null);
    try {
      await loginWithOtp({
        phone,
        code: code.trim(),
        full_name: needsName ? fullName.trim() : undefined,
        preferred_language: language,
      });
      router.replace("/events");
    } catch (err) {
      if (err instanceof ApiError && err.code === "full_name_required") {
        setNeedsName(true);
      } else {
        setError(err);
      }
    } finally {
      setBusy(false);
    }
  }

  function changeNumber() {
    setPhone(null);
    setChallenge(null);
    setNeedsName(false);
    setResendLeft(0);
    setError(null);
    setInfo(null);
  }

  if (!phone) {
    return (
      <>
        <ErrorAlert error={error} />
        <form className="stack" onSubmit={onRequest}>
          <div className="row" style={{ alignItems: "flex-end", flexWrap: "nowrap" }}>
            <label style={{ width: 190, flex: "none" }}>
              Pays
              <select
                value={
                  PHONE_COUNTRIES.find((c) => c.iso === country && c.dial === `+${normalizeCountryCode(countryCode)}`)
                    ?.iso ??
                  PHONE_COUNTRIES.find((c) => c.dial === `+${normalizeCountryCode(countryCode)}`)?.iso ??
                  ""
                }
                onChange={(e) => {
                  const c = PHONE_COUNTRIES.find((x) => x.iso === e.target.value);
                  if (c) {
                    setCountry(c.iso);
                    setCountryCode(c.dial);
                  }
                }}
              >
                {PHONE_COUNTRIES.map((c) => (
                  <option key={c.iso} value={c.iso}>
                    {flagOf(c.iso)} {c.name} ({c.dial})
                  </option>
                ))}
                <option value="" disabled>
                  Autre (indicatif saisi)
                </option>
              </select>
            </label>
            <label style={{ width: 96, flex: "none" }}>
              Indicatif
              <input
                inputMode="tel"
                value={countryCode}
                onChange={(e) => setCountryCode(e.target.value)}
                required
                maxLength={5}
                dir="ltr"
              />
            </label>
            <label style={{ flex: 1 }}>
              Numéro de téléphone
              <input
                type="tel"
                inputMode="tel"
                autoComplete="tel-national"
                value={number}
                onChange={(e) => setNumber(e.target.value)}
                required
                placeholder={countryCode === "+221" ? "77 123 45 67" : ""}
                dir="ltr"
              />
            </label>
          </div>
          {captcha}
          <button type="submit" disabled={busy || !number.trim() || captchaPending}>
            {busy ? "Envoi…" : "Recevoir un code par SMS"}
          </button>
        </form>
      </>
    );
  }

  return (
    <>
      <ErrorAlert error={error} />
      {info && (
        <div className="alert" role="status">
          {info}
        </div>
      )}
      <form className="stack" onSubmit={onVerify}>
        <p className="small">
          Code envoyé au <strong dir="ltr">{formatPhone(phone)}</strong>.
        </p>
        {challenge?.simulated && (
          <div className="alert" role="note">
            <SimBadge />{" "}
            {challenge.simulated_code ? (
              <>
                Aucun SMS réel n&apos;est envoyé. Code :{" "}
                <strong className="mono" style={{ fontSize: "1.25rem", letterSpacing: "0.2em" }}>
                  {challenge.simulated_code}
                </strong>
              </>
            ) : (
              <>Envoi de SMS simulé : aucun SMS réel n&apos;est envoyé.</>
            )}
          </div>
        )}
        <label>
          Code à 6 chiffres
          <input
            value={code}
            onChange={(e) => setCode(e.target.value.replace(/[^0-9]/g, "").slice(0, 6))}
            inputMode="numeric"
            autoComplete="one-time-code"
            required
            dir="ltr"
            style={{ maxWidth: 200, letterSpacing: "0.3em" }}
          />
        </label>
        {needsName && (
          <>
            <p className="small muted">
              Ce numéro n&apos;a pas encore de compte. Indiquez un nom pour le créer (compte participant, sans droits
              d&apos;administration).
            </p>
            <label>
              Nom complet
              <input value={fullName} onChange={(e) => setFullName(e.target.value)} required autoComplete="name" />
            </label>
            <label>
              Langue préférée
              <select value={language} onChange={(e) => setLanguage(e.target.value as Language)}>
                {LANGUAGES.map((l) => (
                  <option key={l.value} value={l.value}>
                    {l.label}
                  </option>
                ))}
              </select>
            </label>
          </>
        )}
        <button type="submit" disabled={busy}>
          {busy ? "Vérification…" : needsName ? "Créer le compte" : "Valider"}
        </button>
        {resendLeft <= 0 && captcha}
        <div className="row between">
          <button
            type="button"
            className="secondary"
            disabled={busy || resendLeft > 0 || captchaPending}
            onClick={() => void requestCode(phone, true)}
          >
            {resendLeft > 0 ? `Renvoyer le code (${resendLeft} s)` : "Renvoyer le code"}
          </button>
          <button type="button" className="secondary" disabled={busy} onClick={changeNumber}>
            Modifier le numéro
          </button>
        </div>
      </form>
    </>
  );
}
