"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useCallback, useEffect, useRef, useState } from "react";
import {
  api,
  type AdminLiveOut,
  type AdminLivesOut,
  type AudienceMemberOut,
  type BanOut,
  type LiveState,
} from "@/lib/api";
import { formatDateTime, formatNumber } from "@/lib/format";
import { ConfirmModal } from "@/components/ConfirmModal";
import { ErrorAlert } from "@/components/ErrorAlert";
import { REFRESH_EVENT } from "@/components/Console";

const PAGE = 50;
const REFRESH_MS = 8000;

const TABS: { state: LiveState; label: string; empty: string }[] = [
  { state: "on_air", label: "En direct", empty: "Aucun live en ce moment." },
  { state: "upcoming", label: "À venir", empty: "Aucun live prévu." },
  { state: "past", label: "Terminés", empty: "Aucun live terminé." },
];

const KINDS: Record<AdminLiveOut["kind"], string> = {
  recital: "Live d'un membre",
  room: "Live d'un salon",
  event: "Scène d'un événement",
};

export default function LivesPage() {
  return (
    <Suspense fallback={<p className="muted">Chargement…</p>}>
      <Lives />
    </Suspense>
  );
}

/** Every live of the platform: who hosts it, who is there, and the button to stop it. */
function Lives() {
  const router = useRouter();
  const wanted = useSearchParams().get("etat");
  const state = TABS.find((t) => t.state === wanted)?.state ?? "on_air";
  const [data, setData] = useState<AdminLivesOut | null>(null);
  const [offset, setOffset] = useState(0);
  const [error, setError] = useState<unknown>(null);
  const [open, setOpen] = useState<string | null>(null);
  const [ending, setEnding] = useState<AdminLiveOut | null>(null);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const asked = useRef(0);

  const load = useCallback(async () => {
    const n = ++asked.current; // a slow answer for another tab is dropped
    try {
      const d = await api.adminLives(state, offset, PAGE);
      if (n !== asked.current) return;
      setData(d);
      setError(null);
    } catch (e) {
      if (n === asked.current) setError(e);
    }
  }, [state, offset]);

  useEffect(() => {
    setData(null);
    void load();
    const refresh = () => void load();
    const timer = window.setInterval(refresh, REFRESH_MS);
    window.addEventListener(REFRESH_EVENT, refresh);
    return () => {
      asked.current++;
      window.clearInterval(timer);
      window.removeEventListener(REFRESH_EVENT, refresh);
    };
  }, [load]);

  const go = (s: LiveState) => {
    setOffset(0);
    setOpen(null);
    router.replace(s === "on_air" ? "/lives" : `/lives?etat=${s}`);
  };

  const end = async () => {
    if (!ending) return;
    setBusy(true);
    setNotice("");
    try {
      await api.endAnyLive(ending, reason.trim());
      setNotice(`« ${ending.title} » est ${ending.state === "on_air" ? "terminé" : "annulé"}.`);
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
      setEnding(null);
      setReason("");
    }
    await load();
  };

  const tab = TABS.find((t) => t.state === state)!;
  const total = data?.counts[state] ?? 0;
  const onAir = ending?.state === "on_air";

  return (
    <>
      <div className="page-head">
        <div>
          <h1>Lives</h1>
          <p className="muted small">
            Tous les lives créés sur NAFAR, même privés. Vous pouvez terminer un live en cours ou annuler un live prévu.
            La page se met à jour toute seule.
          </p>
        </div>
      </div>
      <ErrorAlert error={error} />
      {notice && (
        <div className="alert success" role="status">
          {notice}
        </div>
      )}
      <div className="row live-tabs" role="tablist" aria-label="État des lives">
        {TABS.map((t) => (
          <button
            key={t.state}
            role="tab"
            aria-selected={t.state === state}
            className={t.state === state ? "" : "ghost"}
            onClick={() => go(t.state)}
          >
            {t.label}
            {data && ` · ${formatNumber(data.counts[t.state])}`}
          </button>
        ))}
      </div>
      <section className="card glass">
        {data === null ? (
          !error && <p className="muted">Chargement…</p>
        ) : data.items.length === 0 ? (
          <p className="muted">{tab.empty}</p>
        ) : (
          <ul className="user-list">
            {data.items.map((l) => (
              <LiveCard
                key={`${l.kind}${l.id}`}
                live={l}
                open={open === l.id}
                onToggle={() => setOpen(open === l.id ? null : l.id)}
                onEnd={() => setEnding(l)}
              />
            ))}
          </ul>
        )}
        {(offset > 0 || total > PAGE) && (
          <div className="row">
            <button className="ghost" disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - PAGE))}>
              Précédents
            </button>
            <button className="ghost" disabled={offset + PAGE >= total} onClick={() => setOffset(offset + PAGE)}>
              Suivants
            </button>
          </div>
        )}
      </section>

      <ConfirmModal
        open={ending !== null}
        danger
        busy={busy}
        title={ending ? `${onAir ? "Terminer" : "Annuler"} « ${ending.title} » ?` : ""}
        confirmLabel={onAir ? "Terminer le live" : "Annuler le live"}
        cancelLabel="Retour"
        onConfirm={() => void end()}
        onCancel={() => {
          setEnding(null);
          setReason("");
        }}
      >
        <p>
          {onAir
            ? "Le live s'arrête tout de suite pour tout le monde, et ne peut pas être relancé."
            : "Ce live n'aura pas lieu. L'hôte pourra en créer un autre."}
        </p>
        {ending?.kind !== "event" && (
          <label>
            Raison (facultatif, gardée dans le journal)
            <input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </label>
        )}
      </ConfirmModal>
    </>
  );
}

function when(l: AdminLiveOut): string {
  if (l.state === "on_air") return `en direct depuis ${formatDateTime(l.started_at)}`;
  if (l.state === "upcoming") return `prévu ${formatDateTime(l.scheduled_at)}`;
  return `${l.cancelled ? "annulé" : "terminé"} ${formatDateTime(l.ended_at)}`;
}

function LiveCard({
  live: l,
  open,
  onToggle,
  onEnd,
}: {
  live: AdminLiveOut;
  open: boolean;
  onToggle: () => void;
  onEnd: () => void;
}) {
  return (
    <li className={`user-card${open ? " open" : ""}`}>
      <div className="live-row">
        <button className="user-sum" onClick={onToggle} aria-expanded={open}>
          <span className="avatar" aria-hidden="true">
            {(l.host_name || l.title).trim().charAt(0).toUpperCase() || "?"}
          </span>
          <span className="grow">
            <strong>{l.title}</strong>
            <span className="small muted">
              {[l.host_name || l.place, when(l)].filter(Boolean).join(" · ")}
            </span>
          </span>
          <span className="user-tags">
            {l.state === "on_air" && l.here !== null && <span className="badge ok">{formatNumber(l.here)} en ligne</span>}
            {l.private && <span className="badge">privé</span>}
            {l.late && <span className="badge warn">jamais lancé</span>}
            {l.ended_by_moderator && <span className="badge bad">par l&apos;équipe</span>}
          </span>
        </button>
        {l.can_end && (
          <button className="danger" onClick={onEnd}>
            {l.state === "on_air" ? "Terminer" : "Annuler"}
          </button>
        )}
      </div>
      {open && (
        <div className="user-detail">
          <dl className="facts">
            <div>
              <dt>Type</dt>
              <dd>{KINDS[l.kind]}</dd>
            </div>
            {l.place && (
              <div>
                <dt>{l.kind === "room" ? "Salon" : "Événement"}</dt>
                <dd>{l.event_id ? <Link href={`/events/${l.event_id}/live`}>{l.place}</Link> : l.place}</dd>
              </div>
            )}
            <div>
              <dt>Créé le</dt>
              <dd>{formatDateTime(l.created_at)}</dd>
            </div>
            {l.capacity !== null && (
              <div>
                <dt>Places prises</dt>
                <dd>
                  {formatNumber(l.seats_taken)} / {formatNumber(l.capacity)}
                </dd>
              </div>
            )}
          </dl>
          {l.kind === "recital" ? (
            <People live={l} />
          ) : (
            <p className="muted small">Pour ce type de live, seul le nombre de personnes en ligne est connu.</p>
          )}
        </div>
      )}
    </li>
  );
}

/** Who joined a member's live: online first, the latest to arrive at the top. */
function People({ live }: { live: AdminLiveOut }) {
  const [people, setPeople] = useState<AudienceMemberOut[] | null>(null);
  const [out, setOut] = useState<BanOut[]>([]);
  const [error, setError] = useState<unknown>(null);
  const [asking, setAsking] = useState<AudienceMemberOut | null>(null);
  const [busy, setBusy] = useState(false);
  const active = live.state !== "past";

  const load = useCallback(async () => {
    try {
      const [a, b] = await Promise.all([api.recitalAudience(live.id), api.recitalBans(live.id)]);
      a.sort((x, y) => Number(y.online) - Number(x.online) || y.joined_at.localeCompare(x.joined_at));
      setPeople(a);
      setOut(b);
      setError(null);
    } catch (e) {
      setError(e);
    }
  }, [live.id]);

  useEffect(() => {
    void load();
    if (!active) return;
    const timer = window.setInterval(() => void load(), REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [load, active]);

  const act = async (f: () => Promise<unknown>) => {
    setBusy(true);
    try {
      await f();
      await load();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
      setAsking(null);
    }
  };

  return (
    <div>
      <h3>Personnes dans le live{people && ` · ${formatNumber(people.length)}`}</h3>
      <ErrorAlert error={error} />
      {people?.length === 0 && <p className="muted small">Personne n&apos;a rejoint ce live.</p>}
      <ul className="live-people">
        {people?.map((m) => (
          <li key={m.user_id}>
            <span className={`dot${m.online ? " on" : ""}`} aria-hidden="true" />
            <span className="grow">
              <strong>{m.display_name || "Sans nom"}</strong>
              <span className="small muted">
                {[
                  active && (m.seat === "waiting" ? "en attente d'une place" : m.online ? "en ligne" : "pas en ligne"),
                  m.is_moderator && "modère le live",
                  m.region,
                  `arrivé le ${formatDateTime(m.joined_at)}`,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </span>
            </span>
            {active && (
              <button className="secondary" disabled={busy} onClick={() => setAsking(m)}>
                Faire sortir
              </button>
            )}
          </li>
        ))}
      </ul>
      {out.length > 0 && (
        <>
          <h3>Sortis du live</h3>
          <ul className="live-people">
            {out.map((b) => (
              <li key={b.user_id}>
                <span className="dot" aria-hidden="true" />
                <strong className="grow">{b.display_name || "Sans nom"}</strong>
                {active && (
                  <button className="ghost" disabled={busy} onClick={() => void act(() => api.letBack(live.id, b.user_id))}>
                    Laisser revenir
                  </button>
                )}
              </li>
            ))}
          </ul>
        </>
      )}
      <ConfirmModal
        open={asking !== null}
        danger
        busy={busy}
        title={asking ? `Faire sortir ${asking.display_name} ?` : ""}
        confirmLabel="Faire sortir"
        onConfirm={() => asking && void act(() => api.takeOut(live.id, asking.user_id))}
        onCancel={() => setAsking(null)}
      >
        <p>Cette personne quitte le live tout de suite et ne peut plus y revenir, sauf si vous la laissez revenir.</p>
      </ConfirmModal>
    </div>
  );
}
