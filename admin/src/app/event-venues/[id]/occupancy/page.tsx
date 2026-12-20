"use client";

import { useParams, useRouter } from "next/navigation";
import { useEffect, useRef, useState, type FormEvent } from "react";
import { api, type OccupancyOut as Occupancy } from "@/lib/api";
import { formatNumber } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";
import { ScanConflicts } from "@/components/ScanConflicts";
import { NightControls } from "@/components/NightControls";

const POLL_MS = 10_000;

function pct(n: number, d: number): number {
  if (!d) return 0;
  return Math.min(100, Math.round((n / d) * 100));
}

function tone(p: number): "" | "warn" | "bad" {
  if (p >= 100) return "bad";
  if (p >= 90) return "warn";
  return "";
}

export default function OccupancyPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const [data, setData] = useState<Occupancy | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [updatedAt, setUpdatedAt] = useState<Date | null>(null);
  const [paused, setPaused] = useState(false);
  const abortRef = useRef<AbortController | null>(null);
  const [estimate, setEstimate] = useState<number | "">("");
  const [estBusy, setEstBusy] = useState(false);
  const [estError, setEstError] = useState<unknown>(null);
  const [estSaved, setEstSaved] = useState(false);

  async function saveEstimate(e: FormEvent) {
    e.preventDefault();
    if (estimate === "") return;
    setEstBusy(true);
    setEstError(null);
    setEstSaved(false);
    try {
      setData(await api.setEstimatedAttendance(id, estimate));
      setUpdatedAt(new Date());
      setEstSaved(true);
      setEstimate("");
    } catch (err) {
      setEstError(err);
    } finally {
      setEstBusy(false);
    }
  }

  useEffect(() => {
    let cancelled = false;

    async function tick() {
      if (document.visibilityState === "hidden") return; // save bandwidth when tab is hidden
      abortRef.current?.abort();
      const ctrl = new AbortController();
      abortRef.current = ctrl;
      try {
        const occ = await api.getOccupancy(id, ctrl.signal);
        if (!cancelled) {
          setData(occ);
          setError(null);
          setUpdatedAt(new Date());
        }
      } catch (e) {
        if (!cancelled && !(e instanceof DOMException && e.name === "AbortError")) setError(e);
      }
    }

    void tick();
    if (paused) return () => {
      cancelled = true;
    };
    const handle = window.setInterval(tick, POLL_MS);
    return () => {
      cancelled = true;
      window.clearInterval(handle);
      abortRef.current?.abort();
    };
  }, [id, paused]);

  const cap = data?.approved_capacity ?? 0;
  const presentPct = data ? pct(data.checked_in_present, cap) : 0;
  const estimatedPct = data?.estimated_attendance != null ? pct(data.estimated_attendance, cap) : null;

  return (
    <>
      <p className="small">
        <button className="secondary" onClick={() => router.back()}>
          ← Retour
        </button>
      </p>
      <div className="row between">
        <h1>Occupation du lieu</h1>
        <div className="row small muted">
          <span aria-live="polite">
            {updatedAt ? `Mis à jour à ${updatedAt.toLocaleTimeString("fr-FR")}` : "…"}
            {paused ? " (pause)" : ` · actualisation toutes les ${POLL_MS / 1000} s`}
          </span>
          <button className="secondary" onClick={() => setPaused((p) => !p)}>
            {paused ? "Reprendre" : "Pause"}
          </button>
        </div>
      </div>
      <ErrorAlert error={error} />

      {!data ? (
        <p className="muted">Chargement…</p>
      ) : (
        <>
          {presentPct >= 90 && (
            <div className={`alert ${presentPct >= 100 ? "error" : ""}`} role="alert">
              {presentPct >= 100
                ? "Capacité approuvée atteinte : suspendre les entrées et orienter vers les zones de débordement."
                : "Attention : plus de 90 % de la capacité approuvée est présente."}
            </div>
          )}

          <section className="card">
            <h2>Présence sur site</h2>
            <div className="stats">
              <Stat label="Capacité approuvée" value={data.approved_capacity} />
              <Stat label="Présents (scannés)" value={data.checked_in_present} />
              <Stat label="Estimation de présence (terrain)" value={data.estimated_attendance} />
              <Stat label="Entrées" value={data.entries} />
              <Stat label="Sorties" value={data.exits} />
            </div>
            <div style={{ marginTop: "var(--nf-space-4)" }} className="stack">
              <div>
                <div className="row between small">
                  <span>Présents / capacité</span>
                  <span>{presentPct} %</span>
                </div>
                <div className={`meter ${tone(presentPct)}`} aria-hidden>
                  <span style={{ width: `${presentPct}%` }} />
                </div>
              </div>
              {estimatedPct !== null && (
                <div>
                  <div className="row between small">
                    <span>Estimation / capacité</span>
                    <span>{estimatedPct} %</span>
                  </div>
                  <div className={`meter ${tone(estimatedPct)}`} aria-hidden>
                    <span style={{ width: `${estimatedPct}%` }} />
                  </div>
                </div>
              )}
            </div>
            <p className="muted small">
              « Présents » est calculé à partir des scans d&apos;entrée/sortie (y compris les lots synchronisés hors
              ligne) ; il peut accuser un léger retard si des appareils de scan sont déconnectés. L&apos;estimation est
              saisie par l&apos;équipe du lieu (comptage visuel, zones de débordement).
            </p>
            <form className="row" onSubmit={saveEstimate} style={{ marginTop: "var(--nf-space-3)" }}>
              <label style={{ maxWidth: 280 }}>
                Signaler une estimation de présence
                <input
                  type="number"
                  min={0}
                  value={estimate}
                  onChange={(e) => setEstimate(e.target.value === "" ? "" : Number(e.target.value))}
                />
              </label>
              <button type="submit" disabled={estBusy || estimate === ""} style={{ alignSelf: "flex-end" }}>
                {estBusy ? "Envoi…" : "Enregistrer"}
              </button>
              {estSaved && (
                <span className="small" role="status" style={{ alignSelf: "flex-end" }}>
                  Estimation enregistrée.
                </span>
              )}
            </form>
            <ErrorAlert error={estError} />
          </section>

          <section className="card">
            <h2>Entonnoir des demandes</h2>
            <div className="stats">
              <Stat label="Demandes" value={data.applications} />
              <Stat label="Places demandées (avant tirage)" value={data.applied_seats} />
              <Stat label="Places sélectionnées (confirmation en attente)" value={data.selected_pending_seats} />
              <Stat label="Places confirmées" value={data.confirmed_seats} />
              <Stat label="Places en liste d'attente" value={data.waitlisted_seats} />
              <Stat label="Présents" value={data.checked_in_present} />
            </div>
          </section>

          <NightControls eventVenueId={id} />
          <ScanConflicts eventVenueId={id} />
          <section className="card">
            <h2>À distance</h2>
            <div className="stats">
              <Stat label="Inscriptions au direct (événement)" value={data.remote_registrations} />
            </div>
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
