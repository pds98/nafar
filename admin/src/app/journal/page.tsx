"use client";

import { useEffect, useState } from "react";
import { api, type AuditEntry } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { fold } from "@/lib/nav";
import { ErrorAlert } from "@/components/ErrorAlert";
import { REFRESH_EVENT } from "@/components/Console";

/** Everything that happened on the platform, newest first (append-only audit log). */
export default function JournalPage() {
  const [rows, setRows] = useState<AuditEntry[] | null>(null);
  const [filter, setFilter] = useState("");
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    const load = () =>
      api
        .auditLog({ limit: 300 })
        .then(setRows)
        .catch(setError);
    load();
    window.addEventListener(REFRESH_EVENT, load);
    return () => window.removeEventListener(REFRESH_EVENT, load);
  }, []);

  const f = fold(filter);
  const shown = (rows ?? []).filter(
    (r) => !f || fold(`${r.action} ${r.entity_type} ${JSON.stringify(r.data)}`).includes(f),
  );

  return (
    <>
      <h1>Journal</h1>
      <p className="muted small">
        Chaque action importante, dans l&apos;ordre, sans possibilité de l&apos;effacer : inscriptions, rôles, validations,
        commandes vocales.
      </p>
      <ErrorAlert error={error} />
      <section className="card glass">
        <input
          type="search"
          placeholder="Filtrer : role, voice, suspended, video…"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
          aria-label="Filtrer le journal"
          style={{ width: "100%", marginBottom: 16 }}
        />
        {rows === null ? (
          <p className="muted">Chargement…</p>
        ) : (
          <ol className="feed">
            {shown.map((r) => (
              <li key={r.id}>
                <span className="feed-time">{formatDateTime(r.at)}</span>
                <span>
                  <strong className="mono">{r.action}</strong>{" "}
                  <span className="muted small">
                    {r.entity_type}
                    {Object.keys(r.data ?? {}).length > 0 &&
                      ` · ${Object.entries(r.data)
                        .map(([k, v]) => `${k}: ${typeof v === "object" ? JSON.stringify(v) : String(v)}`)
                        .join(" · ")}`}
                  </span>
                </span>
              </li>
            ))}
          </ol>
        )}
      </section>
    </>
  );
}
