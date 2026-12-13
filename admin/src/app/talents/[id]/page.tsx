"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  api,
  type CandidateIdentityOut,
  type CompetitionAdminOut,
  type ConflictAdminOut,
  type CriterionIn,
  type Decision,
  type ResultRowOut,
} from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";
import {
  COMPETITION_STATUS_LABELS,
  SUBMISSION_STATUS_LABELS,
} from "@/components/Waveform";

/**
 * Committee view of one competition: rubric, jurors, conflicts of interest, results and decisions.
 * Identities appear only in the conflicts panel (to match declarations), never next to marks.
 */
export default function CompetitionPage() {
  const { id } = useParams<{ id: string }>();
  const [comp, setComp] = useState<CompetitionAdminOut | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    try {
      setComp(await api.competitionAdmin(id));
    } catch (e) {
      setError(e);
    }
  }, [id]);

  useEffect(() => {
    void load();
  }, [load]);

  async function run(action: () => Promise<unknown>) {
    setBusy(true);
    setError(null);
    try {
      await action();
      await load();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  if (!comp) {
    return (
      <>
        <ErrorAlert error={error} />
        <p className="muted">Chargement…</p>
      </>
    );
  }
  const editable = comp.status === "draft" || comp.status === "open";

  return (
    <>
      <p className="small">
        <Link href="/talents">← Concours</Link>
      </p>
      <div className="row between">
        <h1>{comp.title}</h1>
        <span className="badge">{COMPETITION_STATUS_LABELS[comp.status]}</span>
      </div>
      <p className="muted small">
        Riwaya {comp.riwaya === "hafs" ? "Hafs" : "Warsh"} · clôture le{" "}
        {formatDateTime(comp.closes_at)} · {comp.jurors_per_submission} jurés
        par audition
        {comp.min_age !== null || comp.max_age !== null
          ? ` · âge ${comp.min_age ?? "—"} à ${comp.max_age ?? "—"} ans`
          : ""}
      </p>
      <ErrorAlert error={error} />

      <section className="card">
        <div className="row between">
          <h2>Étapes</h2>
          <div className="row">
            {comp.status === "draft" && (
              <button
                disabled={busy}
                onClick={() => run(() => api.openCompetition(comp.id))}
              >
                Ouvrir les candidatures
              </button>
            )}
            {comp.status === "open" && (
              <button
                disabled={busy}
                onClick={() => run(() => api.startJudging(comp.id))}
              >
                Clore et lancer l&apos;évaluation
              </button>
            )}
            {comp.status === "judging" && (
              <button
                disabled={busy}
                onClick={() => run(() => api.publishResults(comp.id))}
              >
                Publier les résultats
              </button>
            )}
          </div>
        </div>
        <div className="stats">
          {Object.entries(SUBMISSION_STATUS_LABELS).map(([k, label]) => (
            <div className="stat" key={k}>
              <div className="value">{comp.submissions_by_status[k] ?? 0}</div>
              <div className="label">{label}</div>
            </div>
          ))}
        </div>
        {comp.status === "judging" && comp.missing_juror_slots > 0 && (
          <p className="alert" role="status">
            {comp.missing_juror_slots} place(s) de juré à pourvoir (récusations,
            conflits) : ajoutez un juré.
          </p>
        )}
      </section>

      <RubricEditor comp={comp} editable={editable} onSaved={load} />
      <Jurors comp={comp} onChanged={load} />
      <Conflicts competitionId={comp.id} />
      {(comp.status === "judging" || comp.status === "published") && (
        <Results comp={comp} onDecided={load} />
      )}
    </>
  );
}

function RubricEditor({
  comp,
  editable,
  onSaved,
}: {
  comp: CompetitionAdminOut;
  editable: boolean;
  onSaved: () => void;
}) {
  const [rows, setRows] = useState<CriterionIn[]>(
    comp.criteria.length > 0
      ? comp.criteria.map((c) => ({ ...c }))
      : [
          {
            code: "tajwid",
            label: "Règles de tajwid",
            max_points: 40,
            weight: 1,
          },
        ],
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [saved, setSaved] = useState(false);

  function patch(i: number, p: Partial<CriterionIn>) {
    setRows((r) => r.map((x, j) => (j === i ? { ...x, ...p } : x)));
    setSaved(false);
  }

  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.setRubric(comp.id, rows);
      setSaved(true);
      onSaved();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="card stack" onSubmit={save}>
      <h2>Grille d&apos;évaluation</h2>
      <p className="muted small">
        Chaque juré note chaque critère de 0 au maximum ; le total pondéré est
        ramené sur 100. La grille est figée au lancement de l&apos;évaluation.
      </p>
      <ErrorAlert error={error} />
      <table>
        <thead>
          <tr>
            <th>Code</th>
            <th>Critère</th>
            <th>Max</th>
            <th>Poids</th>
            {editable && <th />}
          </tr>
        </thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={i}>
              <td>
                <input
                  value={r.code}
                  disabled={!editable}
                  pattern="[a-z][a-z0-9_]{1,39}"
                  onChange={(e) => patch(i, { code: e.target.value })}
                  aria-label="Code du critère"
                />
              </td>
              <td>
                <input
                  value={r.label}
                  disabled={!editable}
                  onChange={(e) => patch(i, { label: e.target.value })}
                  aria-label="Libellé"
                />
              </td>
              <td>
                <input
                  type="number"
                  min={1}
                  max={100}
                  value={r.max_points}
                  disabled={!editable}
                  onChange={(e) =>
                    patch(i, { max_points: Number(e.target.value) })
                  }
                  aria-label="Points maximum"
                />
              </td>
              <td>
                <input
                  type="number"
                  min={1}
                  max={10}
                  value={r.weight ?? 1}
                  disabled={!editable}
                  onChange={(e) => patch(i, { weight: Number(e.target.value) })}
                  aria-label="Poids"
                />
              </td>
              {editable && (
                <td>
                  <button
                    type="button"
                    className="secondary"
                    onClick={() => setRows((x) => x.filter((_, j) => j !== i))}
                    disabled={rows.length <= 1}
                  >
                    Retirer
                  </button>
                </td>
              )}
            </tr>
          ))}
        </tbody>
      </table>
      {editable && (
        <div className="row">
          <button
            type="button"
            className="secondary"
            disabled={rows.length >= 12}
            onClick={() =>
              setRows((x) => [
                ...x,
                { code: "", label: "", max_points: 20, weight: 1 },
              ])
            }
          >
            Ajouter un critère
          </button>
          <button type="submit" disabled={busy}>
            {busy ? "Enregistrement…" : "Enregistrer la grille"}
          </button>
          {saved && <span className="small muted">Grille enregistrée.</span>}
        </div>
      )}
    </form>
  );
}

function Jurors({
  comp,
  onChanged,
}: {
  comp: CompetitionAdminOut;
  onChanged: () => void;
}) {
  const [contact, setContact] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function add(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.addJuror(comp.id, contact.trim());
      setContact("");
      onChanged();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="card">
      <h2>Jurés</h2>
      {comp.jurors.length === 0 ? (
        <p className="muted">Aucun juré nommé.</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>Juré</th>
              <th>Auditions confiées</th>
              <th>Notées</th>
            </tr>
          </thead>
          <tbody>
            {comp.jurors.map((j) => (
              <tr key={j.user_id}>
                <td>{j.full_name}</td>
                <td>{j.assigned}</td>
                <td>{j.evaluated}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {comp.status !== "published" && (
        <form className="inline-form" onSubmit={add}>
          <input
            value={contact}
            onChange={(e) => setContact(e.target.value)}
            placeholder="Téléphone (+221…) ou e-mail du juré"
            required
            aria-label="Téléphone ou e-mail du juré"
          />
          <button type="submit" disabled={busy}>
            Nommer juré
          </button>
        </form>
      )}
      <ErrorAlert error={error} />
    </section>
  );
}

function Conflicts({ competitionId }: { competitionId: string }) {
  const [conflicts, setConflicts] = useState<ConflictAdminOut[] | null>(null);
  const [candidates, setCandidates] = useState<CandidateIdentityOut[]>([]);
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    try {
      const [c, cands] = await Promise.all([
        api.listConflicts(competitionId),
        api.competitionCandidates(competitionId),
      ]);
      setConflicts(c);
      setCandidates(cands);
    } catch (e) {
      setError(e);
    }
  }, [competitionId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function review(id: string, candidateId: string | null) {
    setError(null);
    try {
      await api.reviewConflict(id, candidateId);
      await load();
    } catch (e) {
      setError(e);
    }
  }

  return (
    <section className="card">
      <h2>Conflits d&apos;intérêts déclarés</h2>
      <p className="muted small">
        Les jurés nomment les personnes qui leur sont proches. Rapprochez chaque
        déclaration d&apos;un candidat : ses auditions sont alors retirées à ce
        juré, qui n&apos;en est pas informé.
      </p>
      <ErrorAlert error={error} />
      {conflicts === null ? (
        <p className="muted">Chargement…</p>
      ) : conflicts.length === 0 ? (
        <p className="muted">Aucune déclaration.</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>Juré</th>
              <th>Personne déclarée</th>
              <th>Lien</th>
              <th>Candidat concerné</th>
            </tr>
          </thead>
          <tbody>
            {conflicts.map((c) => (
              <tr key={c.id}>
                <td>{c.juror_name}</td>
                <td>{c.person_name}</td>
                <td>{c.relation}</td>
                <td>
                  <select
                    value={c.reviewed ? (c.matched_candidate_id ?? "none") : ""}
                    onChange={(e) => {
                      const v = e.target.value;
                      if (v) void review(c.id, v === "none" ? null : v);
                    }}
                    aria-label="Candidat concerné"
                  >
                    <option value="" disabled>
                      À examiner
                    </option>
                    <option value="none">Aucun candidat concerné</option>
                    {candidates.map((cand) => (
                      <option key={cand.candidate_id} value={cand.candidate_id}>
                        {cand.full_name} · {cand.region} · {cand.birth_year}
                      </option>
                    ))}
                  </select>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  );
}

function Results({
  comp,
  onDecided,
}: {
  comp: CompetitionAdminOut;
  onDecided: () => void;
}) {
  const [rows, setRows] = useState<ResultRowOut[] | null>(null);
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async () => {
    try {
      setRows(await api.results(comp.id));
    } catch (e) {
      setError(e);
    }
  }, [comp.id]);

  useEffect(() => {
    void load();
  }, [load]);

  async function reviewDuplicate(row: ResultRowOut, accept: boolean) {
    setError(null);
    try {
      await api.reviewDuplicate(row.submission_id, accept);
      await load();
      onDecided();
    } catch (e) {
      setError(e);
    }
  }

  async function decide(row: ResultRowOut, decision: Decision) {
    setError(null);
    try {
      await api.decide(
        row.submission_id,
        decision,
        (notes[row.submission_id] ?? "").trim(),
      );
      await load();
      onDecided();
    } catch (e) {
      setError(e);
    }
  }

  return (
    <section className="card">
      <h2>Délibération</h2>
      <p className="muted small">
        Par code anonyme, jamais par classement. Un grand écart entre jurés
        mérite une discussion avant de décider. La décision est prise par des
        personnes et tracée.
      </p>
      <ErrorAlert error={error} />
      {rows === null ? (
        <p className="muted">Chargement…</p>
      ) : rows.length === 0 ? (
        <p className="muted">Aucune audition à délibérer.</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>Code</th>
              <th>Notes</th>
              <th>Moyenne /100</th>
              <th>Écart</th>
              {comp.criteria.map((c) => (
                <th key={c.code}>{c.label}</th>
              ))}
              <th>Décision</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.submission_id}>
                <td className="mono">{r.anon_code}</td>
                <td>
                  {r.status === "duplicate" ? (
                    <div className="stack" style={{ gap: 4 }}>
                      <span className="badge warn">doublon à examiner</span>
                      {comp.status !== "published" && (
                        <div className="row">
                          <button
                            className="secondary"
                            onClick={() => reviewDuplicate(r, true)}
                          >
                            Nouvelle audition
                          </button>
                          <button
                            className="secondary"
                            onClick={() => reviewDuplicate(r, false)}
                          >
                            Copie : refuser
                          </button>
                        </div>
                      )}
                    </div>
                  ) : (
                    `${r.evaluations}/${r.expected}`
                  )}
                </td>
                <td>{r.mean_total ?? "—"}</td>
                <td>{r.spread ?? "—"}</td>
                {comp.criteria.map((c) => (
                  <td key={c.code}>{r.criteria_means[c.code] ?? "—"}</td>
                ))}
                <td>
                  {r.decision ? (
                    <span
                      className={`badge ${r.decision === "qualified" ? "ok" : ""}`}
                      title={r.decision_note ?? ""}
                    >
                      {r.decision === "qualified" ? "Qualifié" : "Non qualifié"}
                    </span>
                  ) : comp.status === "judging" && r.status === "ready" ? (
                    <div className="stack" style={{ gap: 4 }}>
                      <input
                        placeholder="Motif (obligatoire)"
                        value={notes[r.submission_id] ?? ""}
                        onChange={(e) =>
                          setNotes((n) => ({
                            ...n,
                            [r.submission_id]: e.target.value,
                          }))
                        }
                        aria-label={`Motif de la décision pour ${r.anon_code}`}
                      />
                      <div className="row">
                        <button
                          disabled={
                            r.evaluations < r.expected ||
                            (notes[r.submission_id] ?? "").trim().length < 3
                          }
                          onClick={() => decide(r, "qualified")}
                        >
                          Qualifier
                        </button>
                        <button
                          className="secondary"
                          disabled={
                            r.evaluations < r.expected ||
                            (notes[r.submission_id] ?? "").trim().length < 3
                          }
                          onClick={() => decide(r, "not_qualified")}
                        >
                          Ne pas qualifier
                        </button>
                      </div>
                    </div>
                  ) : (
                    "—"
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  );
}
