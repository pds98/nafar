"use client";

import { useEffect, useState, type FormEvent } from "react";
import {
  api,
  newIdempotencyKey,
  type ApplicationOut,
  type AssistedApplicationIn,
  type AssistedOtpOut,
  type EventOut,
} from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";
import { SimBadge } from "@/components/SimBadge";

const STATUS_LABELS: Record<ApplicationOut["status"], string> = {
  applied: "Demande enregistrée — en attente du tirage",
  selected: "Sélectionné",
  waitlisted: "Liste d'attente",
  confirmed: "Confirmé",
  declined: "Refusé",
  expired: "Expiré",
  cancelled: "Annulé",
};

/**
 * "Inscription assistée": staff register someone without a smartphone.
 * 1. `POST /assisted/otp` sends a code by SMS to the person's phone (simulated in the MVP).
 * 2. The person reads the code back; staff submit `POST /events/{id}/assisted-applications`.
 */
export default function AssistedRegistrationPage() {
  const [events, setEvents] = useState<EventOut[]>([]);
  const [eventId, setEventId] = useState("");
  const [phone, setPhone] = useState("");
  const [fullName, setFullName] = useState("");
  const [otp, setOtp] = useState<AssistedOtpOut | null>(null);
  const [code, setCode] = useState("");
  const [mode, setMode] = useState<"physical" | "remote">("physical");
  const [eventVenueId, setEventVenueId] = useState("");
  const [partySize, setPartySize] = useState(1);
  const [accessibility, setAccessibility] = useState(false);
  const [accessibilityNote, setAccessibilityNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [result, setResult] = useState<ApplicationOut | null>(null);
  // One key per submission intent; reused on retry after a network failure.
  const [idemKey, setIdemKey] = useState(newIdempotencyKey);

  useEffect(() => {
    api
      .listEvents()
      .then((list) => setEvents(list.filter((e) => e.status === "registration_open")))
      .catch(setError);
  }, []);

  const event = events.find((e) => e.id === eventId);
  const venues = event?.venues.filter((v) => v.capacity_status === "approved") ?? [];
  const maxParty = event?.max_party_size ?? 6;

  // Any change to the request content = a new intent.
  useEffect(() => {
    setIdemKey(newIdempotencyKey());
  }, [eventId, phone, fullName, code, mode, eventVenueId, partySize, accessibility, accessibilityNote]);

  async function sendOtp(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setResult(null);
    try {
      setOtp(await api.requestAssistedOtp(phone.trim()));
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!event) return;
    setBusy(true);
    setError(null);
    const identity = { phone: phone.trim(), full_name: fullName.trim(), otp_code: code.trim() };
    const payload: AssistedApplicationIn =
      mode === "remote"
        ? { ...identity, mode: "remote" }
        : {
            ...identity,
            mode: "physical",
            event_venue_id: eventVenueId,
            party_size: partySize,
            // category_code omitted: defaults server-side to "general".
            accessibility_needs: accessibility ? accessibilityNote.trim() || "oui" : null,
          };
    try {
      setResult(await api.createAssistedApplication(event.id, payload, idemKey));
      setOtp(null);
      setCode("");
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  function reset() {
    setPhone("");
    setFullName("");
    setOtp(null);
    setCode("");
    setPartySize(1);
    setAccessibility(false);
    setAccessibilityNote("");
    setResult(null);
    setError(null);
  }

  return (
    <>
      <h1>Inscription assistée</h1>
      <p className="muted small">
        Pour les personnes sans smartphone, en centre de diffusion ou au guichet. La personne reçoit un code par SMS et
        vous le communique : son consentement est ainsi vérifié.
      </p>
      <ErrorAlert error={error} />

      {result && (
        <section className="card" role="status">
          <h2>Demande enregistrée</h2>
          <p>
            {result.mode === "remote" ? "Inscription au direct" : `${result.party_size} personne(s)`} —{" "}
            {STATUS_LABELS[result.status]}
          </p>
          <p className="small">
            Numéro de demande : <code>{result.id}</code>
          </p>
          {result.mode === "physical" && (
            <p className="small muted">
              Le résultat du tirage sera envoyé par SMS <SimBadge />. En cas de sélection, la personne aura{" "}
              {event?.confirmation_window_hours ?? 48} h pour confirmer ; sinon la place passe à la liste d&apos;attente.
            </p>
          )}
          <button onClick={reset}>Nouvelle inscription</button>
        </section>
      )}

      {!result && (
        <>
          <form className="card stack" onSubmit={sendOtp} style={{ maxWidth: 720 }}>
            <h2>1. Identité et code de vérification</h2>
            <label>
              Événement (inscriptions ouvertes)
              <select value={eventId} onChange={(e) => setEventId(e.target.value)} required>
                <option value="">— Choisir —</option>
                {events.map((ev) => (
                  <option key={ev.id} value={ev.id}>
                    {ev.title} — {formatDateTime(ev.starts_at)}
                  </option>
                ))}
              </select>
            </label>
            <div className="grid-2">
              <label>
                Nom complet
                <input value={fullName} onChange={(e) => setFullName(e.target.value)} required autoComplete="off" />
              </label>
              <label>
                Téléphone
                <input
                  type="tel"
                  inputMode="tel"
                  value={phone}
                  onChange={(e) => setPhone(e.target.value)}
                  placeholder="+221 77 000 00 00"
                  required
                  autoComplete="off"
                />
              </label>
            </div>
            <div className="row">
              <button type="submit" disabled={busy || !phone.trim() || !eventId}>
                {otp ? "Renvoyer un code" : "Envoyer le code par SMS"}
              </button>
              {otp && (
                <span className="small muted">
                  Code valable jusqu&apos;à {formatDateTime(otp.expires_at)}
                  {otp.simulated && (
                    <>
                      {" "}
                      <SimBadge />
                    </>
                  )}
                </span>
              )}
            </div>
            {otp?.simulated_code && (
              <div className="alert" role="note">
                <SimBadge /> Aucun SMS réel n&apos;est envoyé dans cet environnement. Code :{" "}
                <strong className="mono" style={{ fontSize: "1.25rem", letterSpacing: "0.2em" }}>
                  {otp.simulated_code}
                </strong>
              </div>
            )}
          </form>

          {otp && event && (
            <form className="card stack" onSubmit={submit} style={{ maxWidth: 720 }}>
              <h2>2. Demande</h2>
              <label>
                Code reçu par la personne
                <input
                  value={code}
                  onChange={(e) => setCode(e.target.value)}
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  required
                  style={{ maxWidth: 200 }}
                />
              </label>
              <fieldset className="stack" style={{ border: 0, padding: 0, margin: 0 }}>
                <legend className="small muted">Mode de participation</legend>
                <label className="row" style={{ flexDirection: "row", alignItems: "center" }}>
                  <input
                    type="radio"
                    name="mode"
                    checked={mode === "physical"}
                    onChange={() => setMode("physical")}
                    style={{ width: "auto" }}
                  />
                  Sur place (site principal ou centre de diffusion) — tirage au sort
                </label>
                <label className="row" style={{ flexDirection: "row", alignItems: "center" }}>
                  <input
                    type="radio"
                    name="mode"
                    checked={mode === "remote"}
                    onChange={() => setMode("remote")}
                    disabled={!event.remote_participation_enabled}
                    style={{ width: "auto" }}
                  />
                  À distance (direct, audio seul)
                </label>
              </fieldset>
              {mode === "physical" && (
                <>
                  <label>
                    Lieu
                    <select value={eventVenueId} onChange={(e) => setEventVenueId(e.target.value)} required>
                      <option value="">— Choisir —</option>
                      {venues.map((v) => (
                        <option key={v.event_venue_id} value={v.event_venue_id}>
                          {v.venue.name} ({v.venue.city})
                        </option>
                      ))}
                    </select>
                  </label>
                  <label style={{ maxWidth: 240 }}>
                    Personnes (1 à {maxParty})
                    <input
                      type="number"
                      min={1}
                      max={maxParty}
                      value={partySize}
                      onChange={(e) => setPartySize(Math.max(1, Math.min(maxParty, Number(e.target.value))))}
                    />
                  </label>
                  <label className="row" style={{ flexDirection: "row", alignItems: "center" }}>
                    <input
                      type="checkbox"
                      checked={accessibility}
                      onChange={(e) => setAccessibility(e.target.checked)}
                      style={{ width: "auto" }}
                    />
                    Besoin d&apos;accessibilité (mobilité, vue, ouïe, accompagnant)
                  </label>
                  {accessibility && (
                    <label>
                      Précisions (facultatif)
                      <input value={accessibilityNote} onChange={(e) => setAccessibilityNote(e.target.value)} />
                    </label>
                  )}
                </>
              )}
              <div>
                <button
                  type="submit"
                  disabled={busy || !code.trim() || !fullName.trim() || (mode === "physical" && !eventVenueId)}
                >
                  {busy ? "Envoi…" : mode === "remote" ? "Inscrire pour le direct" : "Envoyer la demande"}
                </button>
              </div>
            </form>
          )}
        </>
      )}
    </>
  );
}
