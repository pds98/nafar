"use client";

import { useEffect, useState } from "react";
import { api, type CourseOut, type TeacherProfileOut, type TeacherStatus } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import {
  COURSE_STATUS_LABELS,
  LANGUAGE_LABELS,
  LEVEL_LABELS,
  TEACHER_STATUS_LABELS,
  riwayaLabel,
} from "@/lib/academy";
import { ErrorAlert } from "@/components/ErrorAlert";

const TONE: Record<TeacherStatus, string> = { pending: "warn", approved: "ok", rejected: "bad", suspended: "bad" };

/** Committee: validate teachers (profile and declared ijaza) and oversee every course of Nafar Academy. */
export default function AcademyCommitteePage() {
  const [teachers, setTeachers] = useState<TeacherProfileOut[] | null>(null);
  const [courses, setCourses] = useState<CourseOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    try {
      const [t, c] = await Promise.all([api.listTeachers(), api.allCourses()]);
      setTeachers(t);
      setCourses(c);
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  const pending = teachers?.filter((t) => t.status === "pending") ?? [];
  const others = teachers?.filter((t) => t.status !== "pending") ?? [];
  const names = new Map((teachers ?? []).map((t) => [t.user_id, t.display_name]));

  return (
    <>
      <h1>Nafar Academy</h1>
      <p className="muted small">
        Le comité vérifie chaque enseignant avant qu&apos;il puisse publier un parcours : identité, ijaza
        déclarée et riwayat enseignées. Un parcours ne mélange jamais Hafs et Warsh. La progression des élèves
        reste privée : aucun classement.
      </p>
      <ErrorAlert error={error} />

      <section className="card">
        <h2>Enseignants à valider</h2>
        {teachers === null ? (
          <p className="muted">Chargement…</p>
        ) : pending.length === 0 ? (
          <p className="muted">Aucune demande en attente.</p>
        ) : (
          <div className="stack">
            {pending.map((t) => (
              <TeacherCard key={t.user_id} t={t} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Enseignants</h2>
        {others.length === 0 ? (
          <p className="muted">Aucun enseignant traité pour le moment.</p>
        ) : (
          <div className="stack">
            {others.map((t) => (
              <TeacherCard key={t.user_id} t={t} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Tous les parcours</h2>
        {courses === null ? (
          <p className="muted">Chargement…</p>
        ) : courses.length === 0 ? (
          <p className="muted">Aucun parcours.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Parcours</th>
                <th>Enseignant</th>
                <th>Riwaya</th>
                <th>Niveau</th>
                <th>Langue</th>
                <th>Étapes</th>
                <th>Places libres</th>
                <th>État</th>
              </tr>
            </thead>
            <tbody>
              {courses.map((c) => (
                <tr key={c.id}>
                  <td>{c.title}</td>
                  <td>{names.get(c.teacher_user_id) ?? c.teacher_name}</td>
                  <td>{riwayaLabel(c.riwaya)}</td>
                  <td>{LEVEL_LABELS[c.level]}</td>
                  <td>{LANGUAGE_LABELS[c.language] ?? c.language}</td>
                  <td>{c.steps.length}</td>
                  <td>
                    {c.seats_left} / {c.max_learners}
                  </td>
                  <td>
                    <span className="badge">{COURSE_STATUS_LABELS[c.status]}</span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </>
  );
}

function TeacherCard({ t, onDone }: { t: TeacherProfileOut; onDone: () => void }) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function review(status: "approved" | "rejected" | "suspended") {
    setBusy(true);
    setError(null);
    try {
      await api.reviewTeacher(t.user_id, status, note.trim());
      setNote("");
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  const needsNote = !note.trim();
  return (
    <div className="card stack" style={{ margin: 0 }}>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <strong>{t.display_name}</strong>
        <span className={`badge ${TONE[t.status]}`}>{TEACHER_STATUS_LABELS[t.status]}</span>
      </div>
      <div className="small">
        Riwayat : {t.riwayat.map(riwayaLabel).join(", ")} · Langues :{" "}
        {t.languages.map((l) => LANGUAGE_LABELS[l] ?? l).join(", ")} · Demande du {formatDateTime(t.created_at)}
      </div>
      {t.bio && <p className="small" style={{ whiteSpace: "pre-wrap" }}>{t.bio}</p>}
      <div className="small">
        <strong>Ijaza déclarée</strong> (à vérifier avec des personnes, jamais automatiquement) :
        <p style={{ whiteSpace: "pre-wrap" }}>{t.ijaza || "Non renseignée"}</p>
      </div>
      {t.review_note && <p className="small muted">Dernière note du comité : {t.review_note}</p>}
      <ErrorAlert error={error} />
      <label>
        Note pour l&apos;enseignant (obligatoire pour refuser ou suspendre)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={1000} />
      </label>
      <div className="row">
        {(t.status === "pending" || t.status === "suspended") && (
          <button disabled={busy} onClick={() => review("approved")}>
            Valider
          </button>
        )}
        {t.status === "pending" && (
          <button className="secondary" disabled={busy || needsNote} onClick={() => review("rejected")}>
            Refuser
          </button>
        )}
        {t.status === "approved" && (
          <button className="danger" disabled={busy || needsNote} onClick={() => review("suspended")}>
            Suspendre
          </button>
        )}
      </div>
    </div>
  );
}
