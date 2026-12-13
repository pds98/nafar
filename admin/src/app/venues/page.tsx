"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { api, type VenueKind, type VenueOut as Venue } from "@/lib/api";
import { VENUE_KIND_LABELS, formatNumber } from "@/lib/format";
import { ConfirmModal } from "@/components/ConfirmModal";
import { ErrorAlert } from "@/components/ErrorAlert";
import { VenueChecklist } from "@/components/VenueChecklist";

const KINDS: { value: VenueKind; label: string }[] = (
  ["mosque", "community_center", "school", "arena", "other"] as VenueKind[]
).map((value) => ({ value, label: VENUE_KIND_LABELS[value] }));

export default function VenuesPage() {
  const [pending, setPending] = useState<Venue[] | null>(null);
  const [approved, setApproved] = useState<Venue[] | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [toApprove, setToApprove] = useState<Venue | null>(null);
  const [busy, setBusy] = useState(false);
  const [approveError, setApproveError] = useState<unknown>(null);
  const [checklistFor, setChecklistFor] = useState<Venue | null>(null);

  const load = useCallback(async () => {
    try {
      const [p, a] = await Promise.all([
        api.listVenues({ status: "pending" }),
        api.listVenues(),
      ]);
      setPending(p);
      setApproved(a);
    } catch (e) {
      setError(e);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function approve() {
    if (!toApprove) return;
    setBusy(true);
    setApproveError(null);
    try {
      await api.approveVenue(toApprove.id);
      setToApprove(null);
      await load();
    } catch (e) {
      setApproveError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <h1>Lieux</h1>
      <ErrorAlert error={error} />

      <section className="card">
        <h2>File de validation ({pending?.length ?? "…"})</h2>
        <p className="muted small">
          Le responsable du lieu coche la checklist de préparation (capacité,
          issues, secours, écran et son, accessibilité, équipe) ; la validation
          n&apos;est possible qu&apos;une fois tout coché.
        </p>
        {pending === null ? (
          <p className="muted">Chargement…</p>
        ) : pending.length === 0 ? (
          <p className="muted">Aucun lieu en attente.</p>
        ) : (
          <VenueTable
            venues={pending}
            action={(v) => (
              <div className="row">
                <button
                  className="secondary"
                  onClick={() => setChecklistFor(v)}
                  aria-label={`Checklist de ${v.name}`}
                >
                  Checklist
                </button>
                <button
                  onClick={() => setToApprove(v)}
                  aria-label={`Valider ${v.name}`}
                >
                  Valider
                </button>
              </div>
            )}
          />
        )}
      </section>

      {checklistFor && (
        <section className="card">
          <div className="row between">
            <h2>Préparation : {checklistFor.name}</h2>
            <button className="secondary" onClick={() => setChecklistFor(null)}>
              Fermer
            </button>
          </div>
          <VenueChecklist venueId={checklistFor.id} onChange={load} />
        </section>
      )}

      <section className="card">
        <h2>Lieux validés ({approved?.length ?? "…"})</h2>
        {!approved || approved.length === 0 ? (
          <p className="muted">—</p>
        ) : (
          <VenueTable
            venues={approved}
            action={(v) => (
              <button
                className="secondary"
                onClick={() => setChecklistFor(v)}
                aria-label={`Checklist de ${v.name}`}
              >
                Checklist
              </button>
            )}
          />
        )}
      </section>

      <CreateVenueForm onCreated={load} />

      <ConfirmModal
        open={toApprove !== null}
        title="Valider ce lieu ?"
        confirmLabel="Valider"
        busy={busy}
        onCancel={() => {
          setToApprove(null);
          setApproveError(null);
        }}
        onConfirm={approve}
      >
        <ErrorAlert error={approveError} />
        {toApprove && (
          <p>
            <strong>{toApprove.name}</strong> — {toApprove.city},{" "}
            {toApprove.region} · capacité max.{" "}
            {formatNumber(toApprove.max_capacity)}
          </p>
        )}
        <p className="small muted">
          Je confirme que les informations de sécurité et de capacité ont été
          vérifiées sur place ou sur dossier.
        </p>
      </ConfirmModal>
    </>
  );
}

function VenueTable({
  venues,
  action,
}: {
  venues: Venue[];
  action?: (v: Venue) => React.ReactNode;
}) {
  return (
    <table>
      <thead>
        <tr>
          <th>Nom</th>
          <th>Ville</th>
          <th>Région</th>
          <th>Type</th>
          <th>Capacité max.</th>
          {action && <th />}
        </tr>
      </thead>
      <tbody>
        {venues.map((v) => (
          <tr key={v.id}>
            <td>{v.name}</td>
            <td>{v.city}</td>
            <td>{v.region}</td>
            <td>{VENUE_KIND_LABELS[v.kind] ?? v.kind}</td>
            <td>{formatNumber(v.max_capacity)}</td>
            {action && <td>{action(v)}</td>}
          </tr>
        ))}
      </tbody>
    </table>
  );
}

function CreateVenueForm({ onCreated }: { onCreated: () => Promise<void> }) {
  const [name, setName] = useState("");
  const [city, setCity] = useState("");
  const [region, setRegion] = useState("");
  const [kind, setKind] = useState<VenueKind>("mosque");
  const [accessibility, setAccessibility] = useState("");
  const [maxCapacity, setMaxCapacity] = useState<number | "">("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.createVenue({
        name: name.trim(),
        city: city.trim(),
        region: region.trim(),
        kind,
        country: "SN",
        max_capacity: Number(maxCapacity),
        accessibility_info: accessibility.trim() || null,
      });
      setName("");
      setCity("");
      setRegion("");
      setMaxCapacity("");
      setAccessibility("");
      await onCreated();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="card stack" onSubmit={onSubmit}>
      <h2>Proposer un lieu</h2>
      <ErrorAlert error={error} />
      <div className="grid-2">
        <label>
          Nom
          <input
            value={name}
            onChange={(e) => setName(e.target.value)}
            required
          />
        </label>
        <label>
          Type
          <select
            value={kind}
            onChange={(e) => setKind(e.target.value as VenueKind)}
          >
            {KINDS.map((k) => (
              <option key={k.value} value={k.value}>
                {k.label}
              </option>
            ))}
          </select>
        </label>
        <label>
          Ville
          <input
            value={city}
            onChange={(e) => setCity(e.target.value)}
            required
          />
        </label>
        <label>
          Région
          <input
            value={region}
            onChange={(e) => setRegion(e.target.value)}
            required
          />
        </label>
        <label>
          Capacité maximale de sécurité
          <input
            type="number"
            min={1}
            value={maxCapacity}
            onChange={(e) =>
              setMaxCapacity(
                e.target.value === "" ? "" : Number(e.target.value),
              )
            }
            required
          />
        </label>
        <label>
          Accessibilité (rampes, places PMR, boucle auditive…)
          <input
            value={accessibility}
            onChange={(e) => setAccessibility(e.target.value)}
          />
        </label>
      </div>
      <div>
        <button type="submit" disabled={busy}>
          {busy ? "Envoi…" : "Soumettre pour validation"}
        </button>
      </div>
    </form>
  );
}
