"use client";

import Link from "next/link";
import { useEffect, useState, type FormEvent } from "react";
import { api, type CompetitionOut, type Riwaya } from "@/lib/api";
import { formatDateTime, localInputToIso } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";
import { COMPETITION_STATUS_LABELS } from "@/components/Waveform";

/** Committee: competitions of Nafar Talents. */
export default function TalentsPage() {
  const [list, setList] = useState<CompetitionOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    try {
      setList(await api.listCompetitions());
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  return (
    <>
      <h1>Nafar Talents</h1>
      <p className="muted small">
        Le comité prépare chaque concours : grille, jurés, puis évaluation
        anonyme. Les jurés n&apos;entendent que la voix ; ni nom, ni visage, ni
        région.
      </p>
      <ErrorAlert error={error} />
      <section className="card">
        <h2>Concours</h2>
        {list === null ? (
          <p className="muted">Chargement…</p>
        ) : list.length === 0 ? (
          <p className="muted">Aucun concours pour le moment.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Titre</th>
                <th>Riwaya</th>
                <th>Clôture</th>
                <th>État</th>
              </tr>
            </thead>
            <tbody>
              {list.map((c) => (
                <tr key={c.id}>
                  <td>
                    <Link href={`/talents/${c.id}`}>{c.title}</Link>
                  </td>
                  <td>{c.riwaya === "hafs" ? "Hafs" : "Warsh"}</td>
                  <td>{formatDateTime(c.closes_at)}</td>
                  <td>
                    <span className="badge">
                      {COMPETITION_STATUS_LABELS[c.status]}
                    </span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
      <CreateCompetition onCreated={load} />
    </>
  );
}

function CreateCompetition({ onCreated }: { onCreated: () => void }) {
  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [riwaya, setRiwaya] = useState<Riwaya>("hafs");
  const [closesAt, setClosesAt] = useState("");
  const [minAge, setMinAge] = useState("");
  const [maxAge, setMaxAge] = useState("");
  const [perSubmission, setPerSubmission] = useState(3);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.createCompetition({
        title: title.trim(),
        description: description.trim(),
        riwaya,
        closes_at: localInputToIso(closesAt),
        min_age: minAge ? Number(minAge) : null,
        max_age: maxAge ? Number(maxAge) : null,
        jurors_per_submission: perSubmission,
      });
      setTitle("");
      setDescription("");
      onCreated();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="card stack" onSubmit={submit} style={{ maxWidth: 640 }}>
      <h2>Nouveau concours</h2>
      <ErrorAlert error={error} />
      <label>
        Titre
        <input
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          required
          minLength={3}
          maxLength={200}
        />
      </label>
      <label>
        Description
        <textarea
          rows={3}
          value={description}
          onChange={(e) => setDescription(e.target.value)}
        />
      </label>
      <div className="grid-2">
        <label>
          Riwaya (jamais mélangées)
          <select
            value={riwaya}
            onChange={(e) => setRiwaya(e.target.value as Riwaya)}
          >
            <option value="hafs">Hafs</option>
            <option value="warsh">Warsh</option>
          </select>
        </label>
        <label>
          Clôture des candidatures
          <input
            type="datetime-local"
            value={closesAt}
            onChange={(e) => setClosesAt(e.target.value)}
            required
          />
        </label>
        <label>
          Âge minimum
          <input
            type="number"
            min={3}
            max={120}
            value={minAge}
            onChange={(e) => setMinAge(e.target.value)}
          />
        </label>
        <label>
          Âge maximum
          <input
            type="number"
            min={3}
            max={120}
            value={maxAge}
            onChange={(e) => setMaxAge(e.target.value)}
          />
        </label>
        <label>
          Jurés par audition
          <input
            type="number"
            min={1}
            max={9}
            value={perSubmission}
            onChange={(e) => setPerSubmission(Number(e.target.value))}
            required
          />
        </label>
      </div>
      <div className="row">
        <button type="submit" disabled={busy}>
          {busy ? "Création…" : "Créer le brouillon"}
        </button>
      </div>
    </form>
  );
}
