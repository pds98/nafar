"use client";

import { useEffect, useState } from "react";
import { api, type ClipOut, type CollectionOut } from "@/lib/api";
import { riwayaLabel } from "@/lib/academy";
import { ErrorAlert } from "@/components/ErrorAlert";

/** Team selections shown in the app's Explore page, in the order chosen here (never by popularity). */
export function Selections() {
  const [cols, setCols] = useState<CollectionOut[] | null>(null);
  const [clips, setClips] = useState<ClipOut[]>([]);
  const [editing, setEditing] = useState<CollectionOut | "new" | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    try {
      const [c, p] = await Promise.all([api.collections(), api.publishedClips()]);
      setCols(c);
      setClips(p);
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  return (
    <section className="card stack">
      <div className="row" style={{ justifyContent: "space-between" }}>
        <h2 style={{ margin: 0 }}>Sélections de l&apos;équipe</h2>
        {editing === null && (
          <button className="secondary" onClick={() => setEditing("new")}>
            Nouvelle sélection
          </button>
        )}
      </div>
      <p className="muted small">
        Elles apparaissent dans « Explorer », dans l&apos;ordre choisi ici. Seules les vidéos publiées peuvent y
        figurer.
      </p>
      <ErrorAlert error={error} />
      {editing !== null && (
        <SelectionForm
          initial={editing === "new" ? null : editing}
          clips={clips}
          onDone={() => {
            setEditing(null);
            void load();
          }}
        />
      )}
      {cols === null ? (
        <p className="muted">Chargement…</p>
      ) : cols.length === 0 ? (
        <p className="muted">Aucune sélection pour l&apos;instant.</p>
      ) : (
        <ul>
          {cols.map((c) => (
            <li key={c.id} className="row" style={{ justifyContent: "space-between" }}>
              <span>
                <strong>{c.title}</strong> · {c.clips} vidéo(s) · ordre {c.position}
                {!c.active && " · masquée"}
              </span>
              <span className="row">
                <button className="secondary" onClick={() => setEditing(c)}>
                  Modifier
                </button>
                <button
                  className="danger"
                  onClick={async () => {
                    try {
                      await api.deleteCollection(c.id);
                      void load();
                    } catch (e) {
                      setError(e);
                    }
                  }}
                >
                  Supprimer
                </button>
              </span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function SelectionForm({
  initial,
  clips,
  onDone,
}: {
  initial: CollectionOut | null;
  clips: ClipOut[];
  onDone: () => void;
}) {
  const [title, setTitle] = useState(initial?.title ?? "");
  const [description, setDescription] = useState(initial?.description ?? "");
  const [position, setPosition] = useState(initial?.position ?? 0);
  const [active, setActive] = useState(initial?.active ?? true);
  const [chosen, setChosen] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    if (initial) {
      api
        .collectionClips(initial.id)
        .then((list) => setChosen(list.map((c) => c.id)))
        .catch(setError);
    }
  }, [initial]);

  function toggle(id: string) {
    setChosen((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]));
  }

  async function save() {
    setBusy(true);
    setError(null);
    const body = { title: title.trim(), description: description.trim(), position, active, clip_ids: chosen };
    try {
      if (initial) await api.updateCollection(initial.id, body);
      else await api.createCollection(body);
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="card stack" style={{ margin: 0 }}>
      <label>
        Titre
        <input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={120} />
      </label>
      <label>
        Description (facultative)
        <input value={description} onChange={(e) => setDescription(e.target.value)} maxLength={500} />
      </label>
      <div className="row">
        <label>
          Ordre d&apos;affichage
          <input type="number" min={0} max={1000} value={position} onChange={(e) => setPosition(Number(e.target.value))} />
        </label>
        <label className="row">
          <input type="checkbox" checked={active} onChange={(e) => setActive(e.target.checked)} /> Visible
        </label>
      </div>
      <div className="small muted">
        Cochez les vidéos dans l&apos;ordre où elles doivent apparaître ({chosen.length} choisie(s)).
      </div>
      <div className="stack" style={{ maxHeight: 320, overflow: "auto" }}>
        {clips.map((c) => (
          <label key={c.id} className="row small">
            <input type="checkbox" checked={chosen.includes(c.id)} onChange={() => toggle(c.id)} />
            {chosen.includes(c.id) && <strong>{chosen.indexOf(c.id) + 1}.</strong>} {c.title} · {c.author_name} ·{" "}
            {riwayaLabel(c.riwaya)}
          </label>
        ))}
      </div>
      <ErrorAlert error={error} />
      <div className="row">
        <button disabled={busy || title.trim().length < 3} onClick={save}>
          Enregistrer
        </button>
        <button className="secondary" onClick={onDone}>
          Annuler
        </button>
      </div>
    </div>
  );
}
