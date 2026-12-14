"use client";

import { useState, type FormEvent } from "react";
import { api, type CourseIn, type CourseLevel, type CourseOut, type Language, type Riwaya } from "@/lib/api";
import { LANGUAGE_LABELS, LEVEL_LABELS, riwayaLabel } from "@/lib/academy";
import { ErrorAlert } from "./ErrorAlert";

const LANGS: Language[] = ["fr", "en", "ar", "wo"];

/** Create a course, or edit one (the riwaya is locked once published). */
export function CourseForm({
  riwayat,
  course,
  onSaved,
}: {
  riwayat: Riwaya[];
  course?: CourseOut;
  onSaved: () => void;
}) {
  const [title, setTitle] = useState(course?.title ?? "");
  const [description, setDescription] = useState(course?.description ?? "");
  const [riwaya, setRiwaya] = useState<Riwaya>(course?.riwaya ?? riwayat[0] ?? "hafs");
  const [level, setLevel] = useState<CourseLevel>(course?.level ?? "beginner");
  const [language, setLanguage] = useState<Language>(course?.language ?? "fr");
  const [mode, setMode] = useState(course?.mode ?? "");
  const [minAge, setMinAge] = useState(course?.min_age?.toString() ?? "");
  const [maxAge, setMaxAge] = useState(course?.max_age?.toString() ?? "");
  const [maxLearners, setMaxLearners] = useState(course?.max_learners ?? 30);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const body: CourseIn = {
      title: title.trim(),
      description: description.trim(),
      riwaya,
      level,
      language,
      mode: mode.trim(),
      min_age: minAge ? Number(minAge) : null,
      max_age: maxAge ? Number(maxAge) : null,
      max_learners: maxLearners,
    };
    try {
      if (course) await api.updateCourse(course.id, body);
      else {
        await api.createCourse(body);
        setTitle("");
        setDescription("");
      }
      onSaved();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  const riwayaLocked = course !== undefined && course.status !== "draft";
  return (
    <form className="card stack" onSubmit={submit} style={{ maxWidth: 720 }}>
      <h2>{course ? "Informations du parcours" : "Nouveau parcours"}</h2>
      <ErrorAlert error={error} />
      <label>
        Titre
        <input value={title} onChange={(e) => setTitle(e.target.value)} required minLength={3} maxLength={200} />
      </label>
      <label>
        Description
        <textarea rows={3} value={description} onChange={(e) => setDescription(e.target.value)} maxLength={4000} />
      </label>
      <div className="grid-2">
        <label>
          Riwaya (une seule par parcours)
          <select value={riwaya} disabled={riwayaLocked} onChange={(e) => setRiwaya(e.target.value as Riwaya)}>
            {riwayat.map((r) => (
              <option key={r} value={r}>
                {riwayaLabel(r)}
              </option>
            ))}
          </select>
        </label>
        <label>
          Niveau
          <select value={level} onChange={(e) => setLevel(e.target.value as CourseLevel)}>
            {(Object.keys(LEVEL_LABELS) as CourseLevel[]).map((l) => (
              <option key={l} value={l}>
                {LEVEL_LABELS[l]}
              </option>
            ))}
          </select>
        </label>
        <label>
          Langue d&apos;enseignement
          <select value={language} onChange={(e) => setLanguage(e.target.value as Language)}>
            {LANGS.map((l) => (
              <option key={l} value={l}>
                {LANGUAGE_LABELS[l]}
              </option>
            ))}
          </select>
        </label>
        <label>
          Lieu ou format (ex. « Daara de Thiès », « En ligne »)
          <input value={mode} onChange={(e) => setMode(e.target.value)} maxLength={120} />
        </label>
        <label>
          Âge minimum
          <input type="number" min={4} max={120} value={minAge} onChange={(e) => setMinAge(e.target.value)} />
        </label>
        <label>
          Âge maximum
          <input type="number" min={4} max={120} value={maxAge} onChange={(e) => setMaxAge(e.target.value)} />
        </label>
        <label>
          Nombre de places
          <input
            type="number"
            min={1}
            max={500}
            value={maxLearners}
            onChange={(e) => setMaxLearners(Number(e.target.value))}
            required
          />
        </label>
      </div>
      <div className="row">
        <button type="submit" disabled={busy || course?.status === "archived"}>
          {course ? "Enregistrer" : "Créer le brouillon"}
        </button>
      </div>
    </form>
  );
}
