"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type FormEvent,
} from "react";
import {
  api,
  type IngestOut,
  type LiveSessionOut,
  type LiveStateOut,
} from "@/lib/api";
import { formatDateTime, formatNumber } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";
import { SimBadge } from "@/components/SimBadge";

const STATE_POLL_MS = 3_000;

/**
 * Control room (stream:manage): main stage on/off, recitation mode, NAFAR Relay program.
 * Committee members use the same page to approve Relay reciters.
 */
export default function LiveControlPage() {
  const { id: eventId } = useParams<{ id: string }>();
  const [sessions, setSessions] = useState<LiveSessionOut[] | null>(null);
  const [selected, setSelected] = useState<LiveSessionOut | null>(null);
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    try {
      const list = await api.listLiveSessions(eventId);
      setSessions(list);
      if (list.length > 0) {
        // The detailed view includes unapproved Relay segments for the control room.
        const current = list.find((s) => s.id === selected?.id) ?? list[0];
        setSelected(await api.getLiveSession(current.id));
      }
    } catch (e) {
      setError(e);
    }
  }, [eventId, selected?.id]);

  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [eventId]);

  return (
    <>
      <p className="small">
        <Link href={`/events/${eventId}`}>← Événement</Link>
      </p>
      <div className="row between">
        <h1>Régie du direct</h1>
        <SimBadge />
      </div>
      <p className="muted small">
        La diffusion est simulée (son de test, jamais de voix). Seule
        l&apos;équipe média de l&apos;événement fait passer un flux à
        l&apos;antenne ; le comité valide chaque récitant du Relay.
      </p>
      <ErrorAlert error={error} />

      {sessions !== null && sessions.length > 1 && (
        <div className="row">
          {sessions.map((s) => (
            <button
              key={s.id}
              className={s.id === selected?.id ? "" : "secondary"}
              onClick={async () => setSelected(await api.getLiveSession(s.id))}
            >
              {s.title}
            </button>
          ))}
        </div>
      )}

      {selected && <SessionControl session={selected} onChange={setSelected} />}
      {(!selected || selected.can_manage) && (
        <CreateSession eventId={eventId} onCreated={load} />
      )}
    </>
  );
}

function SessionControl({
  session,
  onChange,
}: {
  session: LiveSessionOut;
  onChange: (s: LiveSessionOut) => void;
}) {
  const [state, setState] = useState<LiveStateOut | null>(null);
  const [busy, setBusy] = useState(false);
  const onChangeRef = useRef(onChange);
  onChangeRef.current = onChange;
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    let cancelled = false;
    async function tick() {
      try {
        // The session too: another operator (or the committee) may have changed it.
        const [s, fresh] = await Promise.all([
          api.getLiveState(session.id),
          api.getLiveSession(session.id),
        ]);
        if (cancelled) return;
        setState(s);
        onChangeRef.current(fresh);
      } catch {
        /* the state panel is informative; actions report their own errors */
      }
    }
    void tick();
    const h = window.setInterval(tick, STATE_POLL_MS);
    return () => {
      cancelled = true;
      window.clearInterval(h);
    };
  }, [session.id]);

  async function run(action: () => Promise<LiveSessionOut>) {
    setBusy(true);
    setError(null);
    try {
      onChange(await action());
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  const live = session.status === "live";
  const manage = session.can_manage;
  const next = session.relay.find((s) => s.status === "planned");

  return (
    <>
      <section className="card">
        <div className="row between">
          <h2>{session.title}</h2>
          <span className={`badge ${live ? "ok" : ""}`}>
            {live
              ? "À l'antenne"
              : session.status === "scheduled"
                ? "Programmé"
                : "Terminé"}
          </span>
        </div>
        <p className="small muted">
          Prévu le {formatDateTime(session.scheduled_at)}
        </p>
        {session.recitation_active && (
          <p className="recitation-banner" role="status">
            Récitation en cours : les applis retirent compteurs et réactions ;
            seules les lumières restent, en silence.
          </p>
        )}
        <div className="row">
          {manage && session.status === "scheduled" && (
            <button
              disabled={busy}
              onClick={() => run(() => api.startLive(session.id))}
            >
              Lancer le direct
            </button>
          )}
          {manage && live && (
            <>
              <button
                disabled={busy}
                onClick={() =>
                  run(() =>
                    api.setRecitation(session.id, !session.recitation_active),
                  )
                }
              >
                {session.recitation_active
                  ? "Fin de la récitation"
                  : "Début de la récitation"}
              </button>
              <button
                className="secondary"
                disabled={busy}
                onClick={() => run(() => api.endLive(session.id))}
              >
                Terminer le direct
              </button>
            </>
          )}
        </div>
        <ErrorAlert error={error} />
        {manage &&
          session.provider === "cloudflare" &&
          session.status !== "ended" && <IngestPanel sessionId={session.id} />}
        <div className="stats" style={{ marginTop: "var(--nf-space-4)" }}>
          <Stat
            label="Lumières (public, arrondi)"
            value={state?.lights ?? null}
          />
          <Stat
            label={
              session.recitation_active
                ? "Audience (masquée pendant la récitation)"
                : "Audience (public, arrondi)"
            }
            value={state?.audience ?? null}
          />
        </div>
      </section>

      <section className="card">
        <h2>NAFAR Relay</h2>
        {session.relay.length === 0 ? (
          <p className="muted">Aucune ville au programme.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>#</th>
                <th>Ville</th>
                <th>Récitant</th>
                <th>Comité</th>
                <th>État</th>
              </tr>
            </thead>
            <tbody>
              {session.relay.map((s) => (
                <tr key={s.id}>
                  <td>{s.position}</td>
                  <td>
                    {s.city} <span className="muted small">({s.country})</span>
                  </td>
                  <td>{s.reciter_name}</td>
                  <td>
                    {s.approved ? (
                      <span className="badge ok">validé</span>
                    ) : !session.can_approve_relay || s.status !== "planned" ? (
                      <span className="badge">en attente du comité</span>
                    ) : (
                      <button
                        className="secondary"
                        disabled={busy}
                        onClick={() =>
                          run(async () => {
                            await api.approveRelaySegment(s.id);
                            return api.getLiveSession(session.id);
                          })
                        }
                      >
                        Valider (comité)
                      </button>
                    )}
                  </td>
                  <td>
                    {s.status === "on_air" ? (
                      <strong>À l&apos;antenne</strong>
                    ) : s.status === "done" ? (
                      "Passé"
                    ) : (
                      <>
                        À venir
                        {manage && (
                          <button
                            className="secondary"
                            style={{ marginLeft: "var(--nf-space-2)" }}
                            disabled={busy}
                            onClick={() =>
                              run(() => api.withdrawRelaySegment(s.id))
                            }
                          >
                            Retirer
                          </button>
                        )}
                      </>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {manage && live && (
          <p style={{ marginTop: "var(--nf-space-3)" }}>
            <button
              disabled={busy}
              onClick={() => run(() => api.advanceRelay(session.id))}
            >
              {next ? `Passer le micro à ${next.city}` : "Clore le Relay"}
            </button>
          </p>
        )}
        {manage && session.status !== "ended" && (
          <AddSegment sessionId={session.id} onAdded={onChange} />
        )}
      </section>
    </>
  );
}

function AddSegment({
  sessionId,
  onAdded,
}: {
  sessionId: string;
  onAdded: (s: LiveSessionOut) => void;
}) {
  const [city, setCity] = useState("");
  const [country, setCountry] = useState("SN");
  const [reciter, setReciter] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      onAdded(
        await api.addRelaySegment(sessionId, {
          city,
          country: country.toUpperCase(),
          reciter_name: reciter,
        }),
      );
      setCity("");
      setReciter("");
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form
      className="row"
      onSubmit={submit}
      style={{ marginTop: "var(--nf-space-4)" }}
    >
      <label>
        Ville
        <input
          value={city}
          onChange={(e) => setCity(e.target.value)}
          required
          minLength={2}
        />
      </label>
      <label style={{ maxWidth: 90 }}>
        Pays
        <input
          value={country}
          onChange={(e) => setCountry(e.target.value)}
          required
          pattern="[A-Za-z]{2}"
        />
      </label>
      <label>
        Récitant (nom public)
        <input
          value={reciter}
          onChange={(e) => setReciter(e.target.value)}
          required
          minLength={2}
        />
      </label>
      <button type="submit" disabled={busy} style={{ alignSelf: "flex-end" }}>
        Ajouter au programme
      </button>
      <ErrorAlert error={error} />
    </form>
  );
}

function CreateSession({
  eventId,
  onCreated,
}: {
  eventId: string;
  onCreated: () => Promise<void>;
}) {
  const [title, setTitle] = useState("Scène principale");
  const [when, setWhen] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.createLiveSession(eventId, title, new Date(when).toISOString());
      await onCreated();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="card">
      <h2>Programmer un direct</h2>
      <form className="row" onSubmit={submit}>
        <label>
          Titre
          <input
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            required
            minLength={2}
          />
        </label>
        <label>
          Date et heure
          <input
            type="datetime-local"
            value={when}
            onChange={(e) => setWhen(e.target.value)}
            required
          />
        </label>
        <button type="submit" disabled={busy} style={{ alignSelf: "flex-end" }}>
          Programmer
        </button>
      </form>
      <ErrorAlert error={error} />
    </section>
  );
}

function Stat({ label, value }: { label: string; value: number | null }) {
  return (
    <div className="stat">
      <div className="value">{formatNumber(value)}</div>
      <div className="label">{label}</div>
    </div>
  );
}

/** Encoder settings (OBS or hardware encoder in the venue). Fetched on demand and never kept:
 * the stream key works like a password. */
function IngestPanel({ sessionId }: { sessionId: string }) {
  const [ingest, setIngest] = useState<IngestOut | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [busy, setBusy] = useState(false);

  async function show() {
    setBusy(true);
    setError(null);
    try {
      setIngest(await api.getIngest(sessionId));
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="ingest" style={{ marginTop: "var(--nf-space-4)" }}>
      {ingest ? (
        <>
          <p className="small muted">
            À saisir dans l&apos;encodeur de la salle (OBS : Paramètres → Stream
            → Personnalisé). Son de la récitation et une image fixe NAFAR. Ne
            partagez pas la clé.
          </p>
          <dl className="ingest-grid">
            <dt>Serveur RTMPS</dt>
            <dd>
              <code>{ingest.rtmps_url}</code>
            </dd>
            <dt>Clé de stream</dt>
            <dd>
              <code>{ingest.rtmps_key}</code>
            </dd>
            <dt>SRT (réseau instable)</dt>
            <dd>
              <code>{ingest.srt_url}</code> · streamid{" "}
              <code>{ingest.srt_stream_id}</code> · passphrase{" "}
              <code>{ingest.srt_passphrase}</code>
            </dd>
          </dl>
          <button className="secondary" onClick={() => setIngest(null)}>
            Masquer
          </button>
        </>
      ) : (
        <button className="secondary" disabled={busy} onClick={show}>
          Paramètres de l&apos;encodeur
        </button>
      )}
      <ErrorAlert error={error} />
    </div>
  );
}
