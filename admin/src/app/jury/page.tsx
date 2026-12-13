"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  api,
  fetchObjectUrl,
  type CompetitionOut,
  type ConflictOut,
  type JuryAssignmentOut,
} from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { ErrorAlert } from "@/components/ErrorAlert";
import { Waveform } from "@/components/Waveform";

/**
 * Juror's space: anonymous listening. Only a code, a waveform and the voice; no name, face,
 * region or age ever reaches this page (the API has no field for them).
 */
export default function JuryPage() {
  const [items, setItems] = useState<JuryAssignmentOut[] | null>(null);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [error, setError] = useState<unknown>(null);
  const { me } = useAuth();
  const [competitions, setCompetitions] = useState<CompetitionOut[]>([]);

  // Conflicts are declared before judging too: list every competition this person judges.
  useEffect(() => {
    const ids = new Set(
      (me?.roles ?? [])
        .filter((r) => r.role === "juror" && r.scope_type === "competition")
        .map((r) => r.scope_id),
    );
    if (ids.size === 0) return;
    api
      .listCompetitions()
      .then((all) =>
        setCompetitions(
          all.filter((c) => ids.has(c.id) && c.status !== "published"),
        ),
      )
      .catch(setError);
  }, [me]);

  const load = useCallback(async () => {
    try {
      const list = await api.myAssignments();
      setItems(list);
      setSelectedId((cur) =>
        cur && list.some((a) => a.id === cur)
          ? cur
          : ((list.find((a) => !a.evaluation) ?? list[0])?.id ?? null),
      );
    } catch (e) {
      setError(e);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  const selected = items?.find((a) => a.id === selectedId) ?? null;
  const done = items?.filter((a) => a.evaluation).length ?? 0;

  return (
    <>
      <h1>Espace juré</h1>
      <p className="muted small">
        Écoute anonyme : la voix d&apos;abord. Notez chaque critère sans
        chercher à reconnaître la personne ; si vous reconnaissez la voix,
        récusez-vous, l&apos;audition sera confiée à un autre juré.
      </p>
      <ErrorAlert error={error} />
      {items === null ? (
        <p className="muted">Chargement…</p>
      ) : items.length === 0 ? (
        <section className="card">
          <p className="muted">Aucune audition à évaluer pour le moment.</p>
        </section>
      ) : (
        <div className="jury-layout">
          <section className="card">
            <h2>
              Auditions{" "}
              <span className="small muted">
                ({done}/{items.length} notées)
              </span>
            </h2>
            <ul className="jury-list">
              {items.map((a) => (
                <li key={a.id}>
                  <button
                    className={a.id === selectedId ? "" : "secondary"}
                    onClick={() => setSelectedId(a.id)}
                    aria-current={a.id === selectedId}
                  >
                    <span className="mono">{a.anon_code}</span>{" "}
                    {a.evaluation ? "✓" : ""}
                  </button>
                </li>
              ))}
            </ul>
          </section>
          {selected && (
            <Evaluate key={selected.id} item={selected} onDone={load} />
          )}
        </div>
      )}
      {competitions.map((c) => (
        <DeclareConflicts key={c.id} competitionId={c.id} title={c.title} />
      ))}
    </>
  );
}

function Evaluate({
  item,
  onDone,
}: {
  item: JuryAssignmentOut;
  onDone: () => void;
}) {
  const [audioUrl, setAudioUrl] = useState<string | null>(null);
  const [scores, setScores] = useState<Record<string, string>>({});
  const [feedback, setFeedback] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const final = item.evaluation;

  useEffect(() => {
    let url: string | null = null;
    let cancelled = false;
    fetchObjectUrl(item.audio_url)
      .then((u) => {
        url = u;
        if (!cancelled) setAudioUrl(u);
      })
      .catch((e) => !cancelled && setError(e));
    return () => {
      cancelled = true;
      if (url) URL.revokeObjectURL(url);
    };
  }, [item.audio_url]);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const marks = Object.fromEntries(
        item.criteria.map((c) => [c.code, Number(scores[c.code])]),
      );
      await api.evaluate(item.id, marks, feedback.trim());
      onDone();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  async function recuse(reason: "recognised_voice" | "conflict") {
    setBusy(true);
    setError(null);
    try {
      await api.recuse(item.id, reason);
      onDone();
    } catch (err) {
      setError(err);
      setBusy(false);
    }
  }

  return (
    <section className="card stack">
      <div className="row between">
        <h2 className="mono">{item.anon_code}</h2>
        <span className="small muted">
          {item.riwaya === "hafs" ? "Hafs" : "Warsh"}
          {item.duration_s
            ? ` · ${Math.floor(item.duration_s / 60)} min ${Math.round(item.duration_s % 60)} s`
            : ""}
        </span>
      </div>
      <div className="waveform-wrap">
        <Waveform peaks={item.peaks} />
      </div>
      {audioUrl ? (
        <audio
          controls
          src={audioUrl}
          preload="auto"
          style={{ width: "100%" }}
        />
      ) : (
        <p className="muted small">Chargement de l&apos;audio…</p>
      )}
      <ErrorAlert error={error} />
      {final ? (
        <div className="stack">
          <p>
            Notes envoyées (définitives) : <strong>{final.total}/100</strong>
          </p>
          <ul>
            {item.criteria.map((c) => (
              <li key={c.code}>
                {c.label} : {final.scores[c.code]}/{c.max_points}
              </li>
            ))}
          </ul>
          <p className="small muted">Votre retour : {final.feedback}</p>
        </div>
      ) : (
        <form className="stack" onSubmit={submit}>
          {item.criteria.map((c) => (
            <label key={c.code}>
              {c.label} (0 à {c.max_points}
              {c.weight > 1 ? `, poids ${c.weight}` : ""})
              {c.description && (
                <span className="small muted"> · {c.description}</span>
              )}
              <input
                type="number"
                min={0}
                max={c.max_points}
                step={1}
                value={scores[c.code] ?? ""}
                onChange={(e) =>
                  setScores((s) => ({ ...s, [c.code]: e.target.value }))
                }
                required
              />
            </label>
          ))}
          <label>
            Retour écrit pour le candidat (il le lira après la publication, sans
            savoir qui l&apos;a écrit)
            <textarea
              rows={3}
              value={feedback}
              onChange={(e) => setFeedback(e.target.value)}
              minLength={10}
              maxLength={2000}
              required
            />
          </label>
          <div className="row">
            <button type="submit" disabled={busy}>
              Envoyer mes notes (définitif)
            </button>
            <button
              type="button"
              className="secondary"
              disabled={busy}
              onClick={() => recuse("recognised_voice")}
            >
              Je reconnais cette voix
            </button>
            <button
              type="button"
              className="secondary"
              disabled={busy}
              onClick={() => recuse("conflict")}
            >
              Autre conflit d&apos;intérêts
            </button>
          </div>
        </form>
      )}
    </section>
  );
}

function DeclareConflicts({
  competitionId,
  title,
}: {
  competitionId: string;
  title: string;
}) {
  const [list, setList] = useState<ConflictOut[]>([]);
  const [name, setName] = useState("");
  const [relation, setRelation] = useState("");
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    try {
      setList(await api.myConflicts(competitionId));
    } catch (e) {
      setError(e);
    }
  }, [competitionId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function add(e: FormEvent) {
    e.preventDefault();
    setError(null);
    try {
      await api.declareConflict(competitionId, name.trim(), relation.trim());
      setName("");
      setRelation("");
      await load();
    } catch (err) {
      setError(err);
    }
  }

  return (
    <section className="card">
      <h2>Mes conflits d&apos;intérêts · {title}</h2>
      <p className="muted small">
        Nommez les personnes proches de vous qui pourraient concourir (famille,
        élèves, école). Le comité les rapproche des candidats ; vous ne saurez
        pas si l&apos;une d&apos;elles concourt.
      </p>
      {list.length > 0 && (
        <ul>
          {list.map((c) => (
            <li key={c.id}>
              {c.person_name} ({c.relation}){" "}
              {c.reviewed ? "· examiné par le comité" : "· en attente d'examen"}
            </li>
          ))}
        </ul>
      )}
      <form className="inline-form" onSubmit={add}>
        <input
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder="Nom de la personne"
          required
          minLength={2}
          aria-label="Nom de la personne"
        />
        <input
          value={relation}
          onChange={(e) => setRelation(e.target.value)}
          placeholder="Lien (élève, famille…)"
          required
          minLength={2}
          aria-label="Lien"
        />
        <button type="submit">Déclarer</button>
      </form>
      <ErrorAlert error={error} />
    </section>
  );
}
