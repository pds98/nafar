"use client";

import { useEffect, useState } from "react";
import {
  api,
  ApiError,
  CONNECT_RULES_VERSION,
  type ConnectProfileOut,
  type Language,
  type ReportAction,
  type ReportOut,
  type ReportReason,
  type ReportTarget,
  type RoomLiveOut,
  type RoomOut,
} from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { LANGUAGE_LABELS } from "@/lib/academy";
import { ErrorAlert } from "@/components/ErrorAlert";

const REASON_LABELS: Record<ReportReason, string> = {
  spam: "Spam ou publicité",
  harassment: "Harcèlement",
  hate: "Haine ou insulte",
  inappropriate: "Contenu inapproprié",
  minor_safety: "Sécurité d'un enfant",
  other: "Autre",
};

const TARGET_LABELS: Record<ReportTarget, string> = {
  post: "Message",
  live: "Direct",
  room: "Salon",
  member: "Membre",
};

/** What a moderator may do, per kind of reported thing. */
const ACTIONS: Record<ReportTarget, { action: ReportAction; label: string; tone?: string }[]> = {
  post: [
    { action: "remove_post", label: "Retirer le message", tone: "danger" },
    { action: "restore_post", label: "Remettre le message" },
    { action: "remove_member", label: "Retirer l'auteur du salon", tone: "secondary" },
    { action: "ban_user", label: "Exclure de la communauté", tone: "danger" },
  ],
  live: [
    { action: "end_live", label: "Arrêter le direct", tone: "danger" },
    { action: "remove_member", label: "Retirer l'hôte du salon", tone: "secondary" },
    { action: "ban_user", label: "Exclure de la communauté", tone: "danger" },
  ],
  room: [{ action: "suspend_room", label: "Suspendre le salon", tone: "danger" }],
  member: [
    { action: "remove_member", label: "Retirer du salon", tone: "secondary" },
    { action: "ban_user", label: "Exclure de la communauté", tone: "danger" },
  ],
};

const NEEDS_NOTE: ReportAction[] = ["suspend_room", "ban_user"];

/**
 * Nafar Connect moderation: lives where a child appears (outside family rooms), reports, regional rooms.
 * Regional coordinators see their own region; the committee and platform admins see everything.
 */
export default function CommunityModerationPage() {
  const [profile, setProfile] = useState<ConnectProfileOut | null | undefined>(undefined);
  const [lives, setLives] = useState<RoomLiveOut[] | null>(null);
  const [reports, setReports] = useState<ReportOut[] | null>(null);
  const [regional, setRegional] = useState<RoomOut[] | null>(null);
  const [suspended, setSuspended] = useState<RoomOut[] | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    setError(null);
    try {
      const [l, r, g, s] = await Promise.all([
        api.livesToReview(),
        api.listReports(),
        api.listRooms("regional"),
        api.suspendedRooms(),
      ]);
      setLives(l);
      setReports(r);
      setRegional(g);
      setSuspended(s);
    } catch (e) {
      setError(e);
    }
    try {
      setProfile(await api.myConnectProfile());
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) setProfile(null);
      else setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  return (
    <>
      <h1>Communauté (Nafar Connect)</h1>
      <p className="muted small">
        Salons de famille, de communauté et de région. Pas de classement : les salons sont listés par nom, les
        directs par heure. Pendant une récitation, seuls les Lights restent. Un enfant n&apos;a jamais de compte :
        quand un enfant apparaît dans un direct hors salon familial, un modérateur valide le direct avant.
      </p>
      <ErrorAlert error={error} />

      <section className="card">
        <h2>Directs avec un enfant, à valider</h2>
        {lives === null ? (
          <p className="muted">Chargement…</p>
        ) : lives.length === 0 ? (
          <p className="muted">Aucun direct en attente.</p>
        ) : (
          <div className="stack">
            {lives.map((l) => (
              <LiveCard key={l.id} live={l} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Signalements ouverts</h2>
        <p className="small muted">
          La sécurité des enfants passe en premier, puis les plus anciens. La personne qui signale n&apos;est
          jamais montrée. Une décision ferme tous les signalements sur le même contenu.
        </p>
        {reports === null ? (
          <p className="muted">Chargement…</p>
        ) : reports.length === 0 ? (
          <p className="muted">Aucun signalement ouvert.</p>
        ) : (
          <div className="stack">
            {reports.map((r) => (
              <ReportCard key={r.id} report={r} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Salons régionaux</h2>
        {profile === null ? (
          <ProfileForm onDone={load} />
        ) : profile ? (
          <RegionalRoomForm onDone={load} />
        ) : null}
        {regional && regional.length > 0 && (
          <table>
            <thead>
              <tr>
                <th>Salon</th>
                <th>Région</th>
                <th>Langue</th>
                <th>Membres</th>
                <th>Direct</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {regional.map((r) => (
                <tr key={r.id}>
                  <td>{r.name}</td>
                  <td>{r.region}</td>
                  <td>{LANGUAGE_LABELS[r.language] ?? r.language}</td>
                  <td>{r.member_count}</td>
                  <td>{r.live_now ? <span className="badge ok">En direct</span> : "—"}</td>
                  <td>
                    <SuspendButton room={r} onDone={load} />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>

      <section className="card">
        <h2>Salons suspendus</h2>
        {suspended === null ? (
          <p className="muted">Chargement…</p>
        ) : suspended.length === 0 ? (
          <p className="muted">Aucun salon suspendu.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Salon</th>
                <th>Type</th>
                <th>Motif</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {suspended.map((r) => (
                <tr key={r.id}>
                  <td>{r.name}</td>
                  <td>{r.kind === "family" ? "Famille" : r.kind === "regional" ? "Région" : "Communauté"}</td>
                  <td className="small">{r.status_reason}</td>
                  <td>
                    <ReopenButton room={r} onDone={load} />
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

function LiveCard({ live, onDone }: { live: RoomLiveOut; onDone: () => void }) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function review(approve: boolean) {
    setBusy(true);
    setError(null);
    try {
      await api.reviewLive(live.id, approve, note.trim());
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="card stack" style={{ margin: 0 }}>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <strong>{live.title}</strong>
        <span className="badge warn">Enfant présent</span>
      </div>
      <div className="small">
        Salon : {live.room_name} · Hôte (parent ou tuteur, accord donné) : {live.host_name} · Prévu le{" "}
        {formatDateTime(live.scheduled_at)}
      </div>
      <ErrorAlert error={error} />
      <label>
        Note pour l&apos;hôte (obligatoire pour refuser)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} />
      </label>
      <div className="row">
        <button disabled={busy} onClick={() => review(true)}>
          Valider le direct
        </button>
        <button className="secondary" disabled={busy || !note.trim()} onClick={() => review(false)}>
          Refuser
        </button>
      </div>
    </div>
  );
}

function ReportCard({ report, onDone }: { report: ReportOut; onDone: () => void }) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function act(action: ReportAction) {
    setBusy(true);
    setError(null);
    try {
      await api.reviewReport(report.id, action, note.trim());
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  const child = report.reason === "minor_safety";
  return (
    <div className="card stack" style={{ margin: 0 }}>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <strong>
          {TARGET_LABELS[report.target_type]} · {REASON_LABELS[report.reason]}
        </strong>
        <span className={`badge ${child ? "bad" : "warn"}`}>
          {report.reports_on_target} signalement{report.reports_on_target > 1 ? "s" : ""}
        </span>
      </div>
      <div className="small">
        Salon : {report.room_name} · {formatDateTime(report.created_at)}
      </div>
      {report.excerpt && (
        <blockquote className="small" style={{ whiteSpace: "pre-wrap", margin: 0 }}>
          {report.excerpt}
        </blockquote>
      )}
      {report.note && <p className="small muted">Précision : {report.note}</p>}
      <ErrorAlert error={error} />
      <label>
        Note (obligatoire pour suspendre un salon ou exclure quelqu&apos;un)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} />
      </label>
      <div className="row">
        <button className="secondary" disabled={busy} onClick={() => act("dismiss")}>
          Rien à faire
        </button>
        {ACTIONS[report.target_type].map((a) => (
          <button
            key={a.action}
            className={a.tone}
            disabled={busy || (NEEDS_NOTE.includes(a.action) && !note.trim())}
            onClick={() => act(a.action)}
          >
            {a.label}
          </button>
        ))}
        {report.target_type !== "room" && (
          <button
            className="danger"
            disabled={busy || !note.trim()}
            onClick={() => act("suspend_room")}
          >
            Suspendre le salon
          </button>
        )}
      </div>
    </div>
  );
}

function SuspendButton({ room, onDone }: { room: RoomOut; onDone: () => void }) {
  const [error, setError] = useState<unknown>(null);
  async function suspend() {
    const reason = window.prompt(`Motif de la suspension de « ${room.name} » (montré aux membres) :`)?.trim();
    if (!reason) return;
    try {
      await api.setRoomStatus(room.id, "suspended", reason);
      onDone();
    } catch (e) {
      setError(e);
    }
  }
  return (
    <>
      <button className="danger" onClick={suspend}>
        Suspendre
      </button>
      <ErrorAlert error={error} />
    </>
  );
}

function ReopenButton({ room, onDone }: { room: RoomOut; onDone: () => void }) {
  const [error, setError] = useState<unknown>(null);
  async function reopen() {
    try {
      await api.setRoomStatus(room.id, "active", "");
      onDone();
    } catch (e) {
      setError(e);
    }
  }
  return (
    <>
      <button onClick={reopen}>Rouvrir</button>
      <ErrorAlert error={error} />
    </>
  );
}

function ProfileForm({ onDone }: { onDone: () => void }) {
  const [name, setName] = useState("");
  const [adult, setAdult] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function save() {
    setBusy(true);
    setError(null);
    try {
      await api.saveConnectProfile({
        display_name: name.trim(),
        region: "",
        country: null,
        adult,
        rules_version: CONNECT_RULES_VERSION,
      });
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="stack">
      <p className="small">
        Pour ouvrir un salon régional, créez d&apos;abord votre profil communauté (le nom montré aux membres).
      </p>
      <ErrorAlert error={error} />
      <label>
        Nom affiché
        <input value={name} onChange={(e) => setName(e.target.value)} maxLength={80} />
      </label>
      <label className="row">
        <input type="checkbox" checked={adult} onChange={(e) => setAdult(e.target.checked)} />
        J&apos;ai 18 ans ou plus et j&apos;accepte les règles de la communauté ({CONNECT_RULES_VERSION}).
      </label>
      <div>
        <button disabled={busy || name.trim().length < 2 || !adult} onClick={save}>
          Créer mon profil
        </button>
      </div>
    </div>
  );
}

function RegionalRoomForm({ onDone }: { onDone: () => void }) {
  const [name, setName] = useState("");
  const [region, setRegion] = useState("");
  const [language, setLanguage] = useState<Language>("fr");
  const [description, setDescription] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function create() {
    setBusy(true);
    setError(null);
    try {
      await api.createRoom({
        kind: "regional",
        name: name.trim(),
        region: region.trim(),
        language,
        description: description.trim(),
        country: null,
        is_private: false,
        members_can_host: false,
      });
      setName("");
      setRegion("");
      setDescription("");
      onDone();
    } catch (e) {
      setError(e);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="stack" style={{ marginBottom: 16 }}>
      <p className="small muted">
        Un salon régional est public. Seuls la coordination de la région et l&apos;administration peuvent
        l&apos;ouvrir.
      </p>
      <ErrorAlert error={error} />
      <div className="row">
        <label>
          Nom du salon
          <input value={name} onChange={(e) => setName(e.target.value)} maxLength={120} placeholder="Thiès" />
        </label>
        <label>
          Région
          <input value={region} onChange={(e) => setRegion(e.target.value)} maxLength={100} placeholder="Thiès" />
        </label>
        <label>
          Langue
          <select value={language} onChange={(e) => setLanguage(e.target.value as Language)}>
            {(["fr", "wo", "ar", "en"] as Language[]).map((l) => (
              <option key={l} value={l}>
                {LANGUAGE_LABELS[l]}
              </option>
            ))}
          </select>
        </label>
      </div>
      <label>
        Description
        <input value={description} onChange={(e) => setDescription(e.target.value)} maxLength={1000} />
      </label>
      <div>
        <button disabled={busy || name.trim().length < 3 || region.trim().length < 2} onClick={create}>
          Ouvrir le salon régional
        </button>
      </div>
    </div>
  );
}
