"use client";

import Link from "next/link";
import { useEffect, useState, type FormEvent } from "react";
import { ApiError, api, type CourseOut, type Language, type Riwaya, type TeacherProfileOut } from "@/lib/api";
import { COURSE_STATUS_LABELS, LANGUAGE_LABELS, LEVEL_LABELS, TEACHER_STATUS_LABELS, riwayaLabel } from "@/lib/academy";
import { CourseForm } from "@/components/CourseForm";
import { ErrorAlert } from "@/components/ErrorAlert";

const LANGS: Language[] = ["fr", "en", "ar", "wo"];

/** Teacher space: apply (profile and ijaza, reviewed by the committee), then create and follow courses. */
export default function TeachingPage() {
  const [profile, setProfile] = useState<TeacherProfileOut | null | undefined>(undefined);
  const [courses, setCourses] = useState<CourseOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    try {
      const p = await api.myTeacherProfile().catch((e) => {
        if (e instanceof ApiError && e.status === 404) return null;
        throw e;
      });
      setProfile(p);
      setCourses(p?.status === "approved" ? await api.myCourses() : null);
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  return (
    <>
      <h1>Enseigner sur Nafar Academy</h1>
      <p className="muted small">
        Chaque parcours suit une seule riwaya et ne contient que des références (sourate, versets). Vous seul
        validez une étape, après avoir écouté l&apos;élève. Les élèves ne sont jamais classés entre eux.
      </p>
      <ErrorAlert error={error} />
      {profile === undefined ? (
        <p className="muted">Chargement…</p>
      ) : (
        <ProfileForm profile={profile} onSaved={load} />
      )}
      {profile?.status === "approved" && (
        <>
          <section className="card">
            <h2>Mes parcours</h2>
            {courses === null ? (
              <p className="muted">Chargement…</p>
            ) : courses.length === 0 ? (
              <p className="muted">Aucun parcours pour le moment.</p>
            ) : (
              <table>
                <thead>
                  <tr>
                    <th>Parcours</th>
                    <th>Riwaya</th>
                    <th>Niveau</th>
                    <th>Étapes</th>
                    <th>Élèves</th>
                    <th>État</th>
                  </tr>
                </thead>
                <tbody>
                  {courses.map((c) => (
                    <tr key={c.id}>
                      <td>
                        <Link href={`/teaching/${c.id}`}>{c.title}</Link>
                      </td>
                      <td>{riwayaLabel(c.riwaya)}</td>
                      <td>{LEVEL_LABELS[c.level]}</td>
                      <td>{c.steps.length}</td>
                      <td>
                        {c.max_learners - c.seats_left} / {c.max_learners}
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
          <CourseForm riwayat={profile.riwayat} onSaved={load} />
        </>
      )}
    </>
  );
}

function ProfileForm({ profile, onSaved }: { profile: TeacherProfileOut | null; onSaved: () => void }) {
  const [displayName, setDisplayName] = useState(profile?.display_name ?? "");
  const [bio, setBio] = useState(profile?.bio ?? "");
  const [ijaza, setIjaza] = useState(profile?.ijaza ?? "");
  const [riwayat, setRiwayat] = useState<Riwaya[]>(profile?.riwayat ?? ["hafs"]);
  const [languages, setLanguages] = useState<Language[]>(profile?.languages ?? ["fr"]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  function toggle<T>(list: T[], v: T): T[] {
    return list.includes(v) ? list.filter((x) => x !== v) : [...list, v];
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.saveTeacherProfile({ display_name: displayName.trim(), bio: bio.trim(), ijaza: ijaza.trim(), riwayat, languages });
      onSaved();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  const suspended = profile?.status === "suspended";
  return (
    <form className="card stack" onSubmit={submit} style={{ maxWidth: 720 }}>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <h2 style={{ margin: 0 }}>Mon profil d&apos;enseignant</h2>
        {profile && <span className="badge">{TEACHER_STATUS_LABELS[profile.status]}</span>}
      </div>
      {profile?.review_note && <p className="small">Note du comité : {profile.review_note}</p>}
      {profile?.status === "approved" && (
        <p className="small muted">
          Modifier vos riwayat ou votre ijaza renvoie votre profil au comité, et vos cours ne sont plus visibles
          jusqu&apos;à la nouvelle validation.
        </p>
      )}
      <ErrorAlert error={error} />
      <label>
        Nom affiché aux élèves
        <input value={displayName} onChange={(e) => setDisplayName(e.target.value)} required minLength={2} maxLength={120} />
      </label>
      <label>
        Présentation
        <textarea rows={3} value={bio} onChange={(e) => setBio(e.target.value)} maxLength={2000} />
      </label>
      <label>
        Ijaza (chaîne de transmission, maître, année) — vérifiée par le comité
        <textarea rows={3} value={ijaza} onChange={(e) => setIjaza(e.target.value)} maxLength={2000} />
      </label>
      <fieldset className="row">
        <legend>Riwayat enseignées</legend>
        {(["hafs", "warsh"] as Riwaya[]).map((r) => (
          <label key={r} className="row" style={{ gap: 6 }}>
            <input type="checkbox" checked={riwayat.includes(r)} onChange={() => setRiwayat(toggle(riwayat, r))} />
            {riwayaLabel(r)}
          </label>
        ))}
      </fieldset>
      <fieldset className="row">
        <legend>Langues d&apos;enseignement</legend>
        {LANGS.map((l) => (
          <label key={l} className="row" style={{ gap: 6 }}>
            <input type="checkbox" checked={languages.includes(l)} onChange={() => setLanguages(toggle(languages, l))} />
            {LANGUAGE_LABELS[l]}
          </label>
        ))}
      </fieldset>
      <div className="row">
        <button type="submit" disabled={busy || suspended || riwayat.length === 0 || languages.length === 0}>
          {profile ? "Enregistrer" : "Envoyer ma demande au comité"}
        </button>
      </div>
    </form>
  );
}
