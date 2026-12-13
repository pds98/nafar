"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";
import { api } from "@/lib/api";
import { localInputToIso } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";

export default function NewEventPage() {
  const router = useRouter();
  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [startsAt, setStartsAt] = useState("");
  const [closesAt, setClosesAt] = useState("");
  const [confirmHours, setConfirmHours] = useState(48);
  const [maxParty, setMaxParty] = useState(6);
  const [remote, setRemote] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setError(null);
    if (closesAt && startsAt && new Date(closesAt) >= new Date(startsAt)) {
      setError(new Error("La clôture des inscriptions doit précéder le début de l'événement."));
      return;
    }
    setBusy(true);
    try {
      const ev = await api.createEvent({
        title: title.trim(),
        description: description.trim(),
        starts_at: localInputToIso(startsAt),
        registration_closes_at: closesAt ? localInputToIso(closesAt) : null,
        confirmation_window_hours: confirmHours,
        max_party_size: maxParty,
        remote_participation_enabled: remote,
      });
      router.push(`/events/${ev.id}`);
    } catch (err) {
      setError(err);
      setBusy(false);
    }
  }

  return (
    <>
      <h1>Nouvel événement</h1>
      <p className="muted small">
        L&apos;événement est créé en brouillon. Ajoutez ensuite les lieux (capacité approuvée) avant d&apos;ouvrir
        les inscriptions.
      </p>
      <ErrorAlert error={error} />
      <form className="card stack" onSubmit={onSubmit} style={{ maxWidth: 640 }}>
        <label>
          Titre
          <input value={title} onChange={(e) => setTitle(e.target.value)} required maxLength={200} />
        </label>
        <label>
          Description
          <textarea rows={4} value={description} onChange={(e) => setDescription(e.target.value)} />
        </label>
        <div className="grid-2">
          <label>
            Début
            <input type="datetime-local" value={startsAt} onChange={(e) => setStartsAt(e.target.value)} required />
          </label>
          <label>
            Clôture des inscriptions
            <input type="datetime-local" value={closesAt} onChange={(e) => setClosesAt(e.target.value)} />
          </label>
          <label>
            Délai de confirmation (heures)
            <input
              type="number"
              min={1}
              max={336}
              value={confirmHours}
              onChange={(e) => setConfirmHours(Number(e.target.value))}
              required
            />
          </label>
          <label>
            Taille max. d&apos;un groupe
            <input
              type="number"
              min={1}
              max={6}
              value={maxParty}
              onChange={(e) => setMaxParty(Number(e.target.value))}
              required
            />
          </label>
        </div>
        <label className="row" style={{ flexDirection: "row", alignItems: "center" }}>
          <input type="checkbox" checked={remote} onChange={(e) => setRemote(e.target.checked)} style={{ width: "auto" }} />
          Participation à distance (direct, audio seul, salle familiale)
        </label>
        <div className="row">
          <button type="submit" disabled={busy}>
            {busy ? "Création…" : "Créer le brouillon"}
          </button>
          <button type="button" className="secondary" onClick={() => router.back()}>
            Annuler
          </button>
        </div>
      </form>
    </>
  );
}
