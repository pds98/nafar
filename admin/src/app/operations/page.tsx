"use client";

import { useState } from "react";
import { api } from "@/lib/api";
import { ErrorAlert } from "@/components/ErrorAlert";
import { SimBadge } from "@/components/SimBadge";

/** Manual triggers for the backend maintenance jobs (normally run by a scheduler). */
export default function OperationsPage() {
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [log, setLog] = useState<string[]>([]);

  async function run(name: string, fn: () => Promise<string>) {
    setBusy(name);
    setError(null);
    try {
      const msg = await fn();
      setLog((l) => [`${new Date().toLocaleTimeString("fr-FR")} — ${msg}`, ...l].slice(0, 20));
    } catch (e) {
      setError(e);
    } finally {
      setBusy(null);
    }
  }

  return (
    <>
      <h1>Opérations</h1>
      <ErrorAlert error={error} />
      <section className="card stack">
        <h2>Libérer les places non confirmées</h2>
        <p className="small muted">
          Les places sélectionnées non confirmées dans le délai (48 h par défaut) sont libérées et proposées à la liste
          d&apos;attente.
        </p>
        <div>
          <button
            disabled={busy !== null}
            onClick={() =>
              run("release", async () => {
                const r = await api.jobReleaseExpired();
                return `${r.expired} demande(s) expirée(s) libérée(s).`;
              })
            }
          >
            {busy === "release" ? "…" : "Lancer maintenant"}
          </button>
        </div>
      </section>
      <section className="card stack">
        <h2>
          Envoyer les notifications en attente <SimBadge />
        </h2>
        <p className="small muted">Traite la file des SMS et notifications (envoi simulé dans cet environnement).</p>
        <div>
          <button
            disabled={busy !== null}
            onClick={() =>
              run("dispatch", async () => {
                const r = await api.jobDispatchNotifications();
                return `${r.processed} notification(s) traitée(s)${r.simulated ? " (simulé)" : ""}.`;
              })
            }
          >
            {busy === "dispatch" ? "…" : "Lancer maintenant"}
          </button>
        </div>
      </section>
      {log.length > 0 && (
        <section className="card">
          <h2>Journal</h2>
          <ul className="small">
            {log.map((l, i) => (
              <li key={i}>{l}</li>
            ))}
          </ul>
        </section>
      )}
    </>
  );
}
