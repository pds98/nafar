"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import {
  api,
  type CourseStepIn,
  type Riwaya,
  type StepProgressOut,
  type SurahOut,
  type TeachingCourseOut,
  type TeachingLearnerOut,
} from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { COURSE_STATUS_LABELS, STEP_STATE_LABELS, riwayaLabel, stepLabel } from "@/lib/academy";
import { CourseForm } from "@/components/CourseForm";
import { ErrorAlert } from "@/components/ErrorAlert";

/** One course: details, memorisation steps (draft only), and the class with step validation. */
export default function TeachingCoursePage() {
  const { id } = useParams<{ id: string }>();
  const [data, setData] = useState<TeachingCourseOut | null>(null);
  const [riwayat, setRiwayat] = useState<Riwaya[]>([]);
  const [surahs, setSurahs] = useState<SurahOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    try {
      const [d, p] = await Promise.all([api.teachingCourse(id), api.myTeacherProfile()]);
      setData(d);
      setRiwayat(p.riwayat);
      setSurahs(await api.surahs(d.course.riwaya));
    } catch (e) {
      setError(e);
    }
  }, [id]);

  useEffect(() => {
    void load();
  }, [load]);

  async function act(fn: () => Promise<unknown>) {
    setBusy(true);
    setError(null);
    try {
      await fn();
      await load();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  if (!data) {
    return (
      <>
        <ErrorAlert error={error} />
        <p className="muted">Chargement…</p>
      </>
    );
  }
  const { course, learners } = data;
  return (
    <>
      <p className="small">
        <Link href="/teaching">← Mes parcours</Link>
      </p>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <h1 style={{ margin: 0 }}>{course.title}</h1>
        <span className="badge">{COURSE_STATUS_LABELS[course.status]}</span>
      </div>
      <p className="muted small">
        Riwaya {riwayaLabel(course.riwaya)} · {course.max_learners - course.seats_left} élève(s) sur{" "}
        {course.max_learners} places
      </p>
      <ErrorAlert error={error} />
      <div className="row">
        {course.status === "draft" && (
          <button disabled={busy || course.steps.length === 0} onClick={() => act(() => api.publishCourse(id))}>
            Publier le parcours
          </button>
        )}
        {course.status === "published" && (
          <button className="secondary" disabled={busy} onClick={() => act(() => api.archiveCourse(id))}>
            Archiver (plus de nouvelles inscriptions)
          </button>
        )}
      </div>

      {course.status === "draft" ? (
        <StepsEditor key={course.riwaya} courseId={id} initial={course.steps} surahs={surahs} onSaved={load} />
      ) : (
        <section className="card">
          <h2>Étapes de mémorisation</h2>
          <p className="muted small">Les étapes sont figées depuis la publication.</p>
          <ol>
            {course.steps.map((s) => (
              <li key={s.id}>{stepLabel(s, surahs)}</li>
            ))}
          </ol>
        </section>
      )}

      {course.status !== "draft" && (
        <section className="card">
          <h2>Ma classe</h2>
          <p className="muted small">
            Ordre alphabétique. Validez une étape seulement après avoir écouté l&apos;élève (en cours ou par
            appel). Vous voyez le nom de l&apos;élève, jamais son numéro ni sa date de naissance.
          </p>
          {learners.length === 0 ? (
            <p className="muted">Aucun élève inscrit pour le moment.</p>
          ) : (
            <div className="stack">
              {learners.map((l) => (
                <LearnerCard key={l.enrollment_id} learner={l} data={data} surahs={surahs} onDone={load} />
              ))}
            </div>
          )}
        </section>
      )}

      <CourseForm key={course.id + course.status} riwayat={riwayat} course={course} onSaved={load} />
    </>
  );
}

function StepsEditor({
  courseId,
  initial,
  surahs,
  onSaved,
}: {
  courseId: string;
  initial: CourseStepIn[];
  surahs: SurahOut[] | null;
  onSaved: () => void;
}) {
  const [steps, setSteps] = useState<CourseStepIn[]>(
    initial.map(({ surah, ayah_from, ayah_to }) => ({ surah, ayah_from, ayah_to })),
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [saved, setSaved] = useState(false);

  function update(i: number, patch: Partial<CourseStepIn>) {
    setSaved(false);
    setSteps((prev) => prev.map((s, j) => (j === i ? { ...s, ...patch } : s)));
  }

  function setSurah(i: number, surah: number) {
    const max = surahs?.[surah - 1]?.ayahs ?? 1;
    update(i, { surah, ayah_from: 1, ayah_to: max });
  }

  function move(i: number, d: -1 | 1) {
    setSaved(false);
    setSteps((prev) => {
      const next = [...prev];
      const j = i + d;
      if (j < 0 || j >= next.length) return prev;
      [next[i], next[j]] = [next[j], next[i]];
      return next;
    });
  }

  async function save() {
    setBusy(true);
    setError(null);
    try {
      await api.setCourseSteps(courseId, steps);
      setSaved(true);
      onSaved();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="card stack">
      <h2>Étapes de mémorisation</h2>
      <p className="muted small">
        Une étape = une sourate entière ou une plage de versets, numérotés selon la riwaya du parcours. Seules
        les références sont enregistrées, jamais de texte.
      </p>
      <ErrorAlert error={error} />
      {surahs === null ? (
        <p className="muted">Chargement des sourates…</p>
      ) : (
        <table>
          <thead>
            <tr>
              <th>#</th>
              <th>Sourate</th>
              <th>Du verset</th>
              <th>Au verset</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {steps.map((s, i) => {
              const max = surahs[s.surah - 1]?.ayahs ?? 1;
              return (
                <tr key={i}>
                  <td>{i + 1}</td>
                  <td>
                    <select value={s.surah} onChange={(e) => setSurah(i, Number(e.target.value))}>
                      {surahs.map((m) => (
                        <option key={m.number} value={m.number}>
                          {m.number}. {m.name_translit} ({m.name_ar}) — {m.ayahs} v.
                        </option>
                      ))}
                    </select>
                  </td>
                  <td>
                    <input
                      type="number"
                      min={1}
                      max={max}
                      value={s.ayah_from}
                      onChange={(e) => update(i, { ayah_from: Number(e.target.value) })}
                      style={{ width: 80 }}
                    />
                  </td>
                  <td>
                    <input
                      type="number"
                      min={1}
                      max={max}
                      value={s.ayah_to}
                      onChange={(e) => update(i, { ayah_to: Number(e.target.value) })}
                      style={{ width: 80 }}
                    />
                  </td>
                  <td className="row" style={{ gap: 4 }}>
                    <button type="button" className="secondary" onClick={() => move(i, -1)} aria-label="Monter">
                      ↑
                    </button>
                    <button type="button" className="secondary" onClick={() => move(i, 1)} aria-label="Descendre">
                      ↓
                    </button>
                    <button
                      type="button"
                      className="secondary"
                      onClick={() => {
                        setSaved(false);
                        setSteps((prev) => prev.filter((_, j) => j !== i));
                      }}
                    >
                      Retirer
                    </button>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      )}
      <div className="row">
        <button
          type="button"
          className="secondary"
          disabled={!surahs || steps.length >= 200}
          onClick={() => {
            setSaved(false);
            setSteps((prev) => [...prev, { surah: 1, ayah_from: 1, ayah_to: surahs?.[0]?.ayahs ?? 7 }]);
          }}
        >
          Ajouter une étape
        </button>
        <button type="button" disabled={busy || steps.length === 0} onClick={save}>
          Enregistrer les étapes
        </button>
        {saved && <span className="small">Enregistré ✓</span>}
      </div>
    </section>
  );
}

function LearnerCard({
  learner,
  data,
  surahs,
  onDone,
}: {
  learner: TeachingLearnerOut;
  data: TeachingCourseOut;
  surahs: SurahOut[] | null;
  onDone: () => void;
}) {
  const byStep = new Map(learner.progress.map((p) => [p.step_id, p]));
  const validated = learner.progress.filter((p) => p.state === "validated").length;
  return (
    <details className="card" style={{ margin: 0 }}>
      <summary>
        <strong>{learner.learner_name}</strong>
        {learner.is_minor && <span className="badge" style={{ marginLeft: 8 }}>Mineur, suivi par un parent</span>}
        <span className="small muted" style={{ marginLeft: 8 }}>
          {validated} / {data.course.steps.length} étape(s) validée(s) · inscrit le {formatDateTime(learner.enrolled_at)}
        </span>
      </summary>
      <table>
        <tbody>
          {data.course.steps.map((s) => (
            <StepRow
              key={s.id}
              label={stepLabel(s, surahs)}
              enrollmentId={learner.enrollment_id}
              stepId={s.id}
              progress={byStep.get(s.id)}
              onDone={onDone}
            />
          ))}
        </tbody>
      </table>
    </details>
  );
}

function StepRow({
  label,
  enrollmentId,
  stepId,
  progress,
  onDone,
}: {
  label: string;
  enrollmentId: string;
  stepId: string;
  progress: StepProgressOut | undefined;
  onDone: () => void;
}) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function run(fn: () => Promise<unknown>) {
    setBusy(true);
    setError(null);
    try {
      await fn();
      setNote("");
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  const state = progress?.state ?? null;
  return (
    <tr>
      <td>{label}</td>
      <td>
        <span className={`badge ${state === "validated" ? "ok" : state === "ready" ? "warn" : ""}`}>
          {state ? STEP_STATE_LABELS[state] : "Pas commencé"}
        </span>
        {progress?.teacher_note && <div className="small muted">« {progress.teacher_note} »</div>}
        <ErrorAlert error={error} />
      </td>
      <td>
        <input
          placeholder="Un mot pour l'élève (facultatif pour valider)"
          value={note}
          maxLength={500}
          onChange={(e) => setNote(e.target.value)}
        />
      </td>
      <td className="row" style={{ gap: 4 }}>
        {state !== "validated" && (
          <button disabled={busy} onClick={() => run(() => api.validateStep(enrollmentId, stepId, note.trim()))}>
            Valider après écoute
          </button>
        )}
        {state !== null && (
          <button
            className="secondary"
            disabled={busy || !note.trim()}
            title="Écrivez d'abord ce qu'il faut retravailler"
            onClick={() => run(() => api.revisitStep(enrollmentId, stepId, note.trim()))}
          >
            À retravailler
          </button>
        )}
      </td>
    </tr>
  );
}
