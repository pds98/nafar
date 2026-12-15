"use client";

import { useEffect, useState } from "react";
import { api, type DaaraOut, type DaaraStatus, type ImpactSummaryOut, type NeedOut, type NeedStatus } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { LANGUAGE_LABELS, riwayaLabel } from "@/lib/academy";
import { DAARA_STATUS_LABELS, NEED_CATEGORY_LABELS, NEED_STATUS_LABELS, formatXof } from "@/lib/impact";
import { ErrorAlert } from "@/components/ErrorAlert";

const DAARA_TONE: Record<DaaraStatus, string> = { pending: "warn", approved: "ok", rejected: "bad", suspended: "bad" };
const NEED_TONE: Record<NeedStatus, string> = {
  pending: "warn",
  open: "ok",
  funded: "ok",
  closed: "",
  rejected: "bad",
  withdrawn: "",
};

/** Committee and admins: validate daaras and their needs before anyone sees them. Pledges are simulated. */
export default function ImpactCommitteePage() {
  const [daaras, setDaaras] = useState<DaaraOut[] | null>(null);
  const [needs, setNeeds] = useState<NeedOut[] | null>(null);
  const [summary, setSummary] = useState<ImpactSummaryOut | null>(null);
  const [error, setError] = useState<unknown>(null);

  async function load() {
    try {
      const [d, n, s] = await Promise.all([api.reviewDaaras(), api.reviewNeeds(), api.impactSummary()]);
      setDaaras(d);
      setNeeds(n);
      setSummary(s);
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  const pendingDaaras = daaras?.filter((d) => d.status === "pending") ?? [];
  const otherDaaras = [...(daaras?.filter((d) => d.status !== "pending") ?? [])].sort((a, b) =>
    a.name.localeCompare(b.name, "fr"),
  );
  const pendingNeeds = needs?.filter((n) => n.status === "pending") ?? [];
  const activeNeeds = needs?.filter((n) => n.status === "open" || n.status === "funded") ?? [];

  return (
    <>
      <h1>Nafar Impact</h1>
      <p className="muted small">
        Le comité vérifie chaque daara (idéalement par une visite) puis chacun de ses besoins avant qu&apos;ils
        n&apos;apparaissent dans l&apos;application. Aucune fiche d&apos;élève, aucun nom ni photo d&apos;enfant. Aucun
        classement : les daaras sont listés par nom. Les promesses de don sont <strong>simulées</strong> : aucun
        argent ne circule.
      </p>
      <ErrorAlert error={error} />

      {summary && (
        <section className="card">
          <div className="row" style={{ gap: 32 }}>
            <div>
              <div className="small muted">Daaras validés</div>
              <strong>{summary.daaras}</strong>
            </div>
            <div>
              <div className="small muted">Besoins ouverts</div>
              <strong>{summary.open_needs}</strong>
            </div>
            <div>
              <div className="small muted">Besoins clôturés</div>
              <strong>{summary.closed_needs}</strong>
            </div>
            <div>
              <div className="small muted">Promesses (simulées)</div>
              <strong>{formatXof(summary.pledged_xof)}</strong>
            </div>
          </div>
        </section>
      )}

      <section className="card">
        <h2>Daaras à valider</h2>
        {daaras === null ? (
          <p className="muted">Chargement…</p>
        ) : pendingDaaras.length === 0 ? (
          <p className="muted">Aucune demande en attente.</p>
        ) : (
          <div className="stack">
            {pendingDaaras.map((d) => (
              <DaaraCard key={d.id} d={d} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Besoins à valider</h2>
        {needs === null ? (
          <p className="muted">Chargement…</p>
        ) : pendingNeeds.length === 0 ? (
          <p className="muted">Aucun besoin en attente.</p>
        ) : (
          <div className="stack">
            {pendingNeeds.map((n) => (
              <NeedCard key={n.id} n={n} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Besoins en cours</h2>
        {activeNeeds.length === 0 ? (
          <p className="muted">Aucun besoin ouvert.</p>
        ) : (
          <div className="stack">
            {activeNeeds.map((n) => (
              <NeedCard key={n.id} n={n} onDone={load} />
            ))}
          </div>
        )}
      </section>

      <section className="card">
        <h2>Daaras</h2>
        {otherDaaras.length === 0 ? (
          <p className="muted">Aucun daara traité pour le moment.</p>
        ) : (
          <div className="stack">
            {otherDaaras.map((d) => (
              <DaaraCard key={d.id} d={d} onDone={load} />
            ))}
          </div>
        )}
      </section>
    </>
  );
}

function DaaraCard({ d, onDone }: { d: DaaraOut; onDone: () => void }) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function review(status: "approved" | "rejected" | "suspended") {
    setBusy(true);
    setError(null);
    try {
      await api.reviewDaara(d.id, status, note.trim());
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
        <strong>{d.name}</strong>
        <span className={`badge ${DAARA_TONE[d.status]}`}>{DAARA_STATUS_LABELS[d.status]}</span>
      </div>
      <div className="small">
        {d.city}, {d.region} · environ {d.learners_count} apprenants, {d.teachers_count} enseignants
        {d.riwayat.length > 0 && <> · Riwayat : {d.riwayat.map(riwayaLabel).join(", ")}</>}
        {d.languages.length > 0 && <> · Langues : {d.languages.map((l) => LANGUAGE_LABELS[l] ?? l).join(", ")}</>}
        {" · "}Demande du {formatDateTime(d.created_at)}
      </div>
      {d.description && <p className="small" style={{ whiteSpace: "pre-wrap" }}>{d.description}</p>}
      {d.status === "approved" && <div className="small muted">Besoins ouverts : {d.open_needs}</div>}
      {d.review_note && <p className="small muted">Dernière note du comité : {d.review_note}</p>}
      <ErrorAlert error={error} />
      <label>
        Note pour le représentant (obligatoire pour refuser ou suspendre)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={1000} />
      </label>
      <div className="row">
        {(d.status === "pending" || d.status === "suspended") && (
          <button disabled={busy} onClick={() => review("approved")}>
            Valider
          </button>
        )}
        {d.status === "pending" && (
          <button className="secondary" disabled={busy || needsNote} onClick={() => review("rejected")}>
            Refuser
          </button>
        )}
        {d.status === "approved" && (
          <button className="danger" disabled={busy || needsNote} onClick={() => review("suspended")}>
            Suspendre
          </button>
        )}
      </div>
    </div>
  );
}

function NeedCard({ n, onDone }: { n: NeedOut; onDone: () => void }) {
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function review(status: "open" | "rejected" | "closed") {
    setBusy(true);
    setError(null);
    try {
      await api.reviewNeed(n.id, status, note.trim());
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
        <strong>{n.title}</strong>
        <span className={`badge ${NEED_TONE[n.status]}`}>{NEED_STATUS_LABELS[n.status]}</span>
      </div>
      <div className="small">
        {n.daara_name} ({n.city}, {n.region}) · {NEED_CATEGORY_LABELS[n.category]} · Objectif{" "}
        {formatXof(n.target_xof)}
        {n.learners_helped > 0 && <> · pour {n.learners_helped} apprenants</>}
      </div>
      {n.status !== "pending" && (
        <div className="small muted">Promesses simulées : {formatXof(n.pledged_xof)}</div>
      )}
      {n.description && <p className="small" style={{ whiteSpace: "pre-wrap" }}>{n.description}</p>}
      {n.review_note && <p className="small muted">Dernière note du comité : {n.review_note}</p>}
      <ErrorAlert error={error} />
      <label>
        {n.status === "pending"
          ? "Note pour le représentant (obligatoire pour refuser)"
          : "Raison de la clôture (les promesses simulées seront annulées)"}
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={1000} />
      </label>
      <div className="row">
        {n.status === "pending" && (
          <>
            <button disabled={busy} onClick={() => review("open")}>
              Valider et publier
            </button>
            <button className="secondary" disabled={busy || needsNote} onClick={() => review("rejected")}>
              Refuser
            </button>
          </>
        )}
        {(n.status === "open" || n.status === "funded") && (
          <button className="danger" disabled={busy || needsNote} onClick={() => review("closed")}>
            Clôturer (problème)
          </button>
        )}
      </div>
    </div>
  );
}
