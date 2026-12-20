"use client";

import { useEffect, useState } from "react";
import { api, type ClipOut, type CreatorOut } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { riwayaLabel } from "@/lib/academy";
import { ErrorAlert } from "@/components/ErrorAlert";
import { Selections } from "./Selections";

/** Every recitation video is watched and heard by a person before it reaches the feed. */
export default function VideoReviewPage() {
  const [clips, setClips] = useState<ClipOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    try {
      setClips(await api.reviewClips());
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  return (
    <>
      <h1>Vidéos à vérifier</h1>
      <p className="muted small">
        Écoutez chaque récitation en entier avant de la publier : la riwaya annoncée (Hafs ou Warsh, jamais mélangées),
        les versets, et l&apos;absence de voix artificielle. Les vidéos où récite un enfant sont en son seul, sans
        image. Une vidéo signalée trois fois revient ici. Les vidéos sont classées par date d&apos;envoi, jamais par
        popularité.
      </p>
      <ErrorAlert error={error} />
      <Selections />
      <h2>À vérifier</h2>
      {clips === null ? (
        <p className="muted">Chargement…</p>
      ) : clips.length === 0 ? (
        <section className="card">
          <p className="muted">Aucune vidéo en attente.</p>
        </section>
      ) : (
        <div className="stack">
          {clips.map((c) => (
            <ClipCard key={c.id} c={c} onDone={load} />
          ))}
        </div>
      )}
    </>
  );
}

function reference(c: ClipOut): string {
  if (!c.surah) return "Sourate non précisée";
  const name = c.surah_name ? `${c.surah}. ${c.surah_name}` : `Sourate ${c.surah}`;
  if (!c.ayah_from) return name;
  return c.ayah_to && c.ayah_to !== c.ayah_from ? `${name}, versets ${c.ayah_from} à ${c.ayah_to}` : `${name}, verset ${c.ayah_from}`;
}

function ClipCard({ c, onDone }: { c: ClipOut; onDone: () => void }) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [creator, setCreator] = useState<CreatorOut | null>(null);
  const [discovered, setDiscovered] = useState("");

  async function review(decision: "publish" | "reject") {
    setBusy(true);
    setError(null);
    try {
      await api.reviewClip(c.id, decision, note.trim());
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  async function openCreator() {
    try {
      const cr = await api.creator(c.author_id);
      setCreator(cr);
      setDiscovered(cr.discovered_note);
    } catch (e) {
      setError(e);
    }
  }

  async function verify(verified: boolean) {
    setBusy(true);
    setError(null);
    try {
      setCreator(await api.verifyCreator(c.author_id, verified, discovered.trim()));
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="card stack" style={{ margin: 0 }}>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <strong>{c.title}</strong>
        <span className="row" style={{ gap: 6 }}>
          {c.kind === "replay" && <span className="badge">Replay d'un récital</span>}
          {c.kind === "highlight" && <span className="badge">Moment fort, coupé du replay</span>}
          <span className="badge warn">À vérifier</span>
        </span>
      </div>
      <div className="small">
        {c.author_name}
        {c.author_verified && " (talent vérifié)"} · {riwayaLabel(c.riwaya)} · {reference(c)}
        {c.region && <> · {c.region}</>}
        {c.duration_s != null && <> · {Math.round(c.duration_s)} s</>} · envoyée le {formatDateTime(c.created_at)}
      </div>
      {c.features_minor && (
        <p className="small">
          <strong>Un enfant récite :</strong> consentement du parent enregistré, son seul (aucune image conservée).
        </p>
      )}
      {c.description && <p className="small" style={{ whiteSpace: "pre-wrap" }}>{c.description}</p>}
      {c.video_url &&
        (c.audio_only ? (
          <audio controls preload="none" src={c.video_url} style={{ width: "100%" }} />
        ) : (
          <video
            controls
            preload="none"
            poster={c.poster_url ?? undefined}
            src={c.video_url}
            style={{ maxWidth: 320, maxHeight: 480, borderRadius: 12, background: "#081A24" }}
          />
        ))}
      <ErrorAlert error={error} />
      <label>
        Note pour l&apos;auteur (obligatoire pour refuser)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} />
      </label>
      <div className="row">
        <button disabled={busy} onClick={() => review("publish")}>
          Publier
        </button>
        <button className="secondary" disabled={busy || !note.trim()} onClick={() => review("reject")}>
          Refuser
        </button>
        {!creator && (
          <button className="secondary" disabled={busy} onClick={openCreator}>
            Voir le talent
          </button>
        )}
      </div>
      {creator && (
        <div className="card stack" style={{ margin: 0 }}>
          <div className="small">
            <strong>{creator.display_name}</strong> · {creator.region || "région non précisée"} · {creator.clips}{" "}
            vidéo(s) publiée(s) · {creator.verified ? "talent vérifié" : "non vérifié"}
          </div>
          <label>
            Comment ce talent a été découvert (affiché sur sa page)
            <input value={discovered} onChange={(e) => setDiscovered(e.target.value)} maxLength={200} />
          </label>
          <div className="row">
            <button disabled={busy} onClick={() => verify(true)}>
              {creator.verified ? "Mettre à jour" : "Marquer comme talent vérifié"}
            </button>
            {creator.verified && (
              <button className="danger" disabled={busy} onClick={() => verify(false)}>
                Retirer la vérification
              </button>
            )}
          </div>
        </div>
      )}
    </section>
  );
}
