"use client";

import { useCallback, useEffect, useState } from "react";
import { api, ApiError, type ChecklistItemOut } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";

/**
 * Readiness checklist of a venue or broadcast centre. The venue manager ticks each item; the
 * approver reads it (approval is refused by the server until every item is ticked).
 */
export function VenueChecklist({
  venueId,
  onChange,
}: {
  venueId: string;
  onChange?: () => void;
}) {
  const [items, setItems] = useState<ChecklistItemOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [readOnly, setReadOnly] = useState(false);
  const [busy, setBusy] = useState<string | null>(null);

  const load = useCallback(async () => {
    try {
      setItems(await api.getChecklist(venueId));
      setError(null);
    } catch (e) {
      setError(e);
    }
  }, [venueId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function toggle(item: ChecklistItemOut) {
    setBusy(item.item);
    setError(null);
    try {
      setItems(await api.setChecklistItem(venueId, item.item, !item.done));
      onChange?.();
    } catch (e) {
      if (e instanceof ApiError && e.status === 403) setReadOnly(true);
      setError(e);
    } finally {
      setBusy(null);
    }
  }

  if (!items)
    return error ? (
      <ErrorAlert error={error} />
    ) : (
      <p className="muted">Chargement…</p>
    );
  const done = items.filter((i) => i.done).length;

  return (
    <div className="stack">
      <p className="small">
        <strong>
          {done} / {items.length}
        </strong>{" "}
        point(s) validé(s) par le responsable du lieu.{" "}
        {done < items.length && (
          <span className="muted">
            La validation reste impossible tant que tout n&apos;est pas coché.
          </span>
        )}
      </p>
      <ul className="checklist">
        {items.map((i) => (
          <li key={i.item}>
            <label className="row">
              <input
                type="checkbox"
                checked={i.done}
                disabled={readOnly || busy !== null}
                onChange={() => void toggle(i)}
              />
              <span>
                {i.label}
                {i.checked_at && (
                  <span className="muted small">
                    {" "}
                    · {formatDateTime(i.checked_at)}
                  </span>
                )}
                {i.note && <span className="muted small"> · {i.note}</span>}
              </span>
            </label>
          </li>
        ))}
      </ul>
      {readOnly && (
        <p className="muted small">
          Seul le responsable du lieu coche ces points.
        </p>
      )}
      <ErrorAlert error={error} />
    </div>
  );
}
