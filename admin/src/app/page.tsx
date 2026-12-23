"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { api, type OverviewOut } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { formatDateTime, formatNumber } from "@/lib/format";
import { REFRESH_EVENT, useConsole } from "@/components/Console";
import { ErrorAlert } from "@/components/ErrorAlert";
import { Icon } from "@/components/Icon";

const QUEUES: { key: keyof OverviewOut["queues"]; label: string; href: string }[] = [
  { key: "videos", label: "Vidéos à écouter", href: "/videos" },
  { key: "reports", label: "Signalements", href: "/community" },
  { key: "teachers", label: "Enseignants", href: "/academy" },
  { key: "daaras", label: "Daaras et besoins", href: "/impact" },
  { key: "venues", label: "Lieux", href: "/venues" },
];

const ACTIONS: Record<string, string> = {
  "user.registered": "s'est inscrit",
  "users.listed": "a consulté les inscrits",
  "user.suspended": "a suspendu un compte",
  "user.reset_code_issued": "a donné un code de récupération",
  "user.password_reset": "a changé son mot de passe",
  "recital.ended": "a terminé un live",
  "recital.banned": "a fait sortir quelqu'un d'un live",
  "recital.unbanned": "a laissé revenir quelqu'un dans un live",
  "room_live.ended": "a terminé un live de salon",
  "live.ended": "a terminé la scène d'un événement",
  "admin.lives_viewed": "a consulté les lives",
  "user.reactivated": "a réactivé un compte",
  "role.assigned": "a donné un rôle",
  "role.revoked": "a retiré un rôle",
  "role.granted_cli": "rôle donné depuis le serveur",
  "admin.voice_command": "a donné une commande vocale",
};

function greeting() {
  const h = new Date().getHours();
  return h < 5 ? "Bonne nuit" : h < 12 ? "Bonjour" : h < 18 ? "Bon après-midi" : "Bonsoir";
}

function ago(iso: string) {
  const s = Math.max(0, (Date.now() - new Date(iso).getTime()) / 1000);
  if (s < 60) return "à l'instant";
  if (s < 3600) return `il y a ${Math.floor(s / 60)} min`;
  if (s < 86400) return `il y a ${Math.floor(s / 3600)} h`;
  return formatDateTime(iso);
}

/** Cockpit: the whole platform at a glance, refreshed every 30 seconds while the page is open. */
export default function Cockpit() {
  const { me } = useAuth();
  const { listen, voiceSupported } = useConsole();
  const isAdmin = !!me?.roles.some((r) => r.role === "platform_admin");
  const [o, setO] = useState<OverviewOut | null>(null);
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(() => {
    if (!isAdmin) return;
    api
      .overview()
      .then((d) => {
        setO(d);
        setError(null);
      })
      .catch(setError);
  }, [isAdmin]);

  useEffect(() => {
    load();
    const t = window.setInterval(() => document.visibilityState === "visible" && load(), 30_000);
    window.addEventListener(REFRESH_EVENT, load);
    return () => {
      window.clearInterval(t);
      window.removeEventListener(REFRESH_EVENT, load);
    };
  }, [load]);

  const first = me?.full_name.split(" ")[0] ?? "";
  const waiting = o ? Object.values(o.queues).reduce((a, b) => a + b, 0) : 0;

  return (
    <>
      <section className="hero">
        <div>
          <p className="eyebrow">{new Date().toLocaleDateString("fr-FR", { weekday: "long", day: "numeric", month: "long" })}</p>
          <h1 className="hero-title">
            {greeting()}
            {first ? `, ${first}` : ""}.
          </h1>
          <p className="hero-sub">
            {o
              ? waiting
                ? `${waiting} ${waiting > 1 ? "choses attendent" : "chose attend"} votre décision. ${o.users_24h} ${o.users_24h > 1 ? "nouveaux inscrits" : "nouvel inscrit"} en 24 h.`
                : `Tout est à jour. ${o.users_24h} ${o.users_24h > 1 ? "nouveaux inscrits" : "nouvel inscrit"} en 24 h.`
              : isAdmin
                ? "Je rassemble les chiffres…"
                : "Choisissez un espace dans le menu."}
          </p>
        </div>
        <button className={`orb hero-orb`} onClick={listen} aria-label="Parler au cockpit">
          <span className="orb-core">
            <Icon name="mic" size={30} />
          </span>
          <span className="orb-ring r1" />
          <span className="orb-ring r2" />
          <span className="orb-ring r3" />
          <span className="orb-label">{voiceSupported ? "Parlez-moi" : "Commande"}</span>
        </button>
      </section>

      <ErrorAlert error={error} />

      {isAdmin && (
        <>
          <section className="kpis">
            <Kpi label="Inscrits" value={o?.users_total} href="/users" accent>
              {o && <Spark points={o.signups_14d.map((p) => p.count)} />}
            </Kpi>
            <Kpi label="Dernières 24 h" value={o?.users_24h} href="/users" />
            <Kpi label="7 derniers jours" value={o?.users_7d} href="/users" />
            <Kpi label="En direct" value={o?.live_now} href="/lives" live={!!o?.live_now} />
            <Kpi label="Vidéos publiées" value={o?.clips_published} href="/videos" />
            <Kpi label="Récitals à venir" value={o?.recitals_upcoming} href="/lives?etat=upcoming" />
          </section>

          <div className="cockpit-grid">
            <section className="card glass">
              <div className="card-head">
                <h2>Nouveaux inscrits</h2>
                <Link href="/users" className="link-arrow">
                  Tout voir <Icon name="arrow" size={16} />
                </Link>
              </div>
              {!o ? (
                <Skeleton rows={4} />
              ) : o.recent_signups.length === 0 ? (
                <p className="muted">Personne ne s&apos;est encore inscrit.</p>
              ) : (
                <ul className="people">
                  {o.recent_signups.map((u) => (
                    <li key={u.id}>
                      <Link href={`/users?q=${encodeURIComponent(u.full_name)}`} className="person">
                        <span className="avatar" aria-hidden="true">
                          {u.full_name.trim().charAt(0).toUpperCase()}
                        </span>
                        <span className="grow">
                          <strong>{u.full_name}</strong>
                          <span className="small muted">{ago(u.created_at)}</span>
                        </span>
                        <Icon name="arrow" size={16} />
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
            </section>

            <section className="card glass">
              <div className="card-head">
                <h2>À décider</h2>
                <span className={`badge ${waiting ? "warn" : "ok"}`}>{waiting ? `${waiting} en attente` : "À jour"}</span>
              </div>
              <ul className="queues">
                {QUEUES.map((q) => (
                  <li key={q.key}>
                    <Link href={q.href} className={`queue${o && o.queues[q.key] ? " hot" : ""}`}>
                      <span>{q.label}</span>
                      <span className="queue-n">{o ? formatNumber(o.queues[q.key]) : "·"}</span>
                    </Link>
                  </li>
                ))}
              </ul>
            </section>

            <section className="card glass wide">
              <div className="card-head">
                <h2>
                  <span className="pulse-dot" aria-hidden="true" /> Activité en direct
                </h2>
                <Link href="/journal" className="link-arrow">
                  Journal complet <Icon name="arrow" size={16} />
                </Link>
              </div>
              {!o ? (
                <Skeleton rows={5} />
              ) : (
                <ol className="feed">
                  {o.activity.map((a) => (
                    <li key={a.id}>
                      <span className="feed-time">{ago(a.at)}</span>
                      <span>
                        <strong>{a.actor}</strong> {ACTIONS[a.action] ?? a.action.replace(/[._]/g, " ")}
                      </span>
                    </li>
                  ))}
                </ol>
              )}
            </section>
          </div>
        </>
      )}
    </>
  );
}

function Kpi({
  label,
  value,
  href,
  accent,
  live,
  children,
}: {
  label: string;
  value: number | undefined;
  href: string;
  accent?: boolean;
  live?: boolean;
  children?: React.ReactNode;
}) {
  return (
    <Link href={href} className={`kpi glass${accent ? " accent" : ""}${live ? " live" : ""}`}>
      <span className="kpi-label">
        {live && <span className="pulse-dot red" aria-hidden="true" />}
        {label}
      </span>
      <span className="kpi-value">{value === undefined ? "·" : formatNumber(value)}</span>
      {children}
    </Link>
  );
}

/** 14-day sign-up curve. */
function Spark({ points }: { points: number[] }) {
  const max = Math.max(1, ...points);
  const w = 160;
  const h = 40;
  const step = w / Math.max(1, points.length - 1);
  const xy = points.map((p, i) => [i * step, h - 4 - (p / max) * (h - 8)] as const);
  const line = xy.map(([x, y], i) => `${i ? "L" : "M"}${x.toFixed(1)},${y.toFixed(1)}`).join(" ");
  return (
    <svg className="spark" viewBox={`0 0 ${w} ${h}`} preserveAspectRatio="none" aria-label="Inscriptions des 14 derniers jours">
      <defs>
        <linearGradient id="sparkfill" x1="0" x2="0" y1="0" y2="1">
          <stop offset="0" stopColor="currentColor" stopOpacity="0.35" />
          <stop offset="1" stopColor="currentColor" stopOpacity="0" />
        </linearGradient>
      </defs>
      <path d={`${line} L${w},${h} L0,${h} Z`} fill="url(#sparkfill)" />
      <path d={line} fill="none" stroke="currentColor" strokeWidth="2" vectorEffect="non-scaling-stroke" />
    </svg>
  );
}

function Skeleton({ rows }: { rows: number }) {
  return (
    <div className="skeleton" aria-hidden="true">
      {Array.from({ length: rows }, (_, i) => (
        <span key={i} />
      ))}
    </div>
  );
}
