"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { api, type DashboardOut } from "@/lib/api";
import { VENUE_KIND_LABELS, formatNumber } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";

/** Refreshed every 5 s: never more than one poll behind the gates (exit criterion: under 10 s). */
const POLL_MS = 5_000;

export default function DashboardPage() {
  const { id } = useParams<{ id: string }>();
  const [data, setData] = useState<DashboardOut | null>(null);
  const [error, setError] = useState<unknown>(null);
  const abortRef = useRef<AbortController | null>(null);

  useEffect(() => {
    let cancelled = false;
    async function tick() {
      if (document.visibilityState === "hidden") return;
      abortRef.current?.abort();
      const ctrl = new AbortController();
      abortRef.current = ctrl;
      try {
        const d = await api.getDashboard(id, ctrl.signal);
        if (!cancelled) {
          setData(d);
          setError(null);
        }
      } catch (e) {
        if (
          !cancelled &&
          !(e instanceof DOMException && e.name === "AbortError")
        )
          setError(e);
      }
    }
    void tick();
    const handle = window.setInterval(tick, POLL_MS);
    return () => {
      cancelled = true;
      window.clearInterval(handle);
      abortRef.current?.abort();
    };
  }, [id]);

  return (
    <>
      <p className="small">
        <Link href={`/events/${id}`}>← Événement</Link>
      </p>
      <div className="row between">
        <h1>Tableau de bord</h1>
        <span className="small muted" aria-live="polite">
          {data
            ? `Données de ${new Date(data.generated_at).toLocaleTimeString("fr-FR")}`
            : "…"}{" "}
          · actualisation toutes les {POLL_MS / 1000} s
        </span>
      </div>
      <ErrorAlert error={error} />
      {!data ? (
        <p className="muted">Chargement…</p>
      ) : (
        <>
          <section className="card">
            <h2>Ensemble de l&apos;événement</h2>
            <div className="stats">
              <Stat label="Demandes" value={data.applications} />
              <Stat label="Places confirmées" value={data.confirmed_seats} />
              <Stat
                label="Présents (scannés)"
                value={data.checked_in_present}
              />
              {data.event_wide && (
                <>
                  <Stat
                    label="Inscriptions au direct"
                    value={data.remote_registrations}
                  />
                  <Stat label="Lumières NAFAR Light" value={data.lights} />
                </>
              )}
            </div>
            {!data.event_wide && (
              <p className="small muted">
                Vous voyez les lieux dont vous avez la charge ; l&apos;audience
                en ligne et les lumières sont réservées à l&apos;organisation de
                l&apos;événement.
              </p>
            )}
          </section>

          {data.event_wide && (
            <section className="card">
              <h2>En ligne</h2>
              {data.live.length === 0 ? (
                <p className="muted">Aucun direct programmé.</p>
              ) : (
                <table>
                  <thead>
                    <tr>
                      <th>Direct</th>
                      <th>État</th>
                      <th>Audience estimée</th>
                      <th>Par pays (≥ 500)</th>
                    </tr>
                  </thead>
                  <tbody>
                    {data.live.map((l) => (
                      <tr key={l.session_id}>
                        <td>{l.title}</td>
                        <td>
                          {l.status === "live" ? "À l'antenne" : "Programmé"}
                          {l.recitation_active && " · récitation"}
                        </td>
                        <td>
                          {l.audience === null
                            ? "indisponible"
                            : formatNumber(l.audience)}
                        </td>
                        <td className="small">
                          {Object.entries(l.audience_by_country)
                            .map(([cc, n]) => `${cc} ${formatNumber(n)}`)
                            .join(" · ") || "—"}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
              <p className="muted small">
                Audience estimée : auditeurs distincts sur la dernière minute
                (jetons de lecture anonymes). Aucun pays n&apos;apparaît sous
                500 auditeurs.
              </p>
            </section>
          )}

          <section className="card">
            <h2>Lieux et centres de diffusion</h2>
            <table>
              <thead>
                <tr>
                  <th>Lieu</th>
                  <th>Type</th>
                  <th>Capacité</th>
                  <th>Demandes</th>
                  <th>Confirmés</th>
                  <th>Présents</th>
                  <th>Estimation terrain</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {data.venues.map((v) => (
                  <tr key={v.event_venue_id}>
                    <td>
                      {v.venue_name}{" "}
                      <span className="muted small">· {v.city}</span>
                    </td>
                    <td>{VENUE_KIND_LABELS[v.kind] ?? v.kind}</td>
                    <td>{formatNumber(v.approved_capacity)}</td>
                    <td>{formatNumber(v.applications)}</td>
                    <td>{formatNumber(v.confirmed_seats)}</td>
                    <td>
                      {formatNumber(v.checked_in_present)}
                      {v.approved_capacity > 0 &&
                        v.checked_in_present >= v.approved_capacity && (
                          <span className="badge bad"> plein</span>
                        )}
                    </td>
                    <td>{formatNumber(v.estimated_attendance)}</td>
                    <td>
                      <Link
                        href={`/event-venues/${v.event_venue_id}/occupancy`}
                      >
                        Détail
                      </Link>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        </>
      )}
    </>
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
