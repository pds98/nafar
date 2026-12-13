"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { api, ApiError, type ScanConflictOut } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";

const RESULT_FR: Record<string, string> = {
  rejected_already_inside:
    "Billet déjà entré (utilisé à deux entrées hors ligne ?)",
  rejected_not_inside: "Sortie d'une personne non enregistrée à l'intérieur",
  rejected_revoked: "Billet annulé, accepté avec une liste ancienne",
};

/**
 * Offline scans a gate accepted but the server refused at sync. The person may be
 * inside: a supervisor checks on site, then records what was done.
 */
export function ScanConflicts({ eventVenueId }: { eventVenueId: string }) {
  const [items, setItems] = useState<ScanConflictOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [forbidden, setForbidden] = useState(false);

  const load = useCallback(async () => {
    try {
      setItems(await api.getScanConflicts(eventVenueId));
      setError(null);
    } catch (e) {
      if (e instanceof ApiError && e.status === 403) setForbidden(true);
      else setError(e);
    }
  }, [eventVenueId]);

  useEffect(() => {
    void load();
    // Gates sync whenever they find the network: keep the list fresh while the page is open.
    const timer = window.setInterval(() => void load(), 30_000);
    return () => window.clearInterval(timer);
  }, [load]);

  if (forbidden) return null; // reserved to entrance staff of this venue

  return (
    <section className="card">
      <h2>Passages à vérifier</h2>
      <p className="muted">
        Entrées acceptées par un appareil hors ligne puis refusées à la
        synchronisation (par exemple un même billet présenté à deux portes). La
        personne est peut-être à l&apos;intérieur : vérifiez sur place, puis
        notez ce qui a été fait.
      </p>
      <ErrorAlert error={error} />
      {items === null ? (
        <p className="muted">Chargement…</p>
      ) : items.length === 0 ? (
        <p>Aucun passage à vérifier.</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>Heure (appareil)</th>
              <th>Motif</th>
              <th>Moyen</th>
              <th>Appareil</th>
              <th>Suite donnée</th>
            </tr>
          </thead>
          <tbody>
            {items.map((c) => (
              <ConflictRow key={c.scan_id} item={c} onDone={load} />
            ))}
          </tbody>
        </table>
      )}
    </section>
  );
}

function ConflictRow({
  item,
  onDone,
}: {
  item: ScanConflictOut;
  onDone: () => Promise<void>;
}) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.reviewScanConflict(item.scan_id, note.trim());
      await onDone();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <tr>
      <td>{formatDateTime(item.scanned_at)}</td>
      <td>
        {item.direction === "in" ? "Entrée" : "Sortie"} :{" "}
        {RESULT_FR[item.result] ?? item.result}
      </td>
      <td>{item.method === "code" ? "Code SMS" : "QR"}</td>
      <td>
        <code>{item.device_id}</code>
      </td>
      <td>
        {!item.can_review ? (
          <span className="muted">À clôturer par un superviseur</span>
        ) : (
          <form onSubmit={submit} className="inline-form">
            <input
              aria-label="Suite donnée"
              value={note}
              onChange={(e) => setNote(e.target.value)}
              placeholder="Ex. vérifié, personne raccompagnée"
              minLength={3}
              maxLength={500}
              required
            />
            <button
              className="btn secondary"
              disabled={busy || note.trim().length < 3}
            >
              Marquer vérifié
            </button>
          </form>
        )}
        <ErrorAlert error={error} />
      </td>
    </tr>
  );
}
