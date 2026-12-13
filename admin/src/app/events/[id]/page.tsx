"use client";

import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import {
  api,
  type AllocationRunOut,
  type EventOut,
  type EventSessionOut,
  type EventVenueOut,
  type SensitiveActionOut,
  type VenueOut,
} from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { VENUE_KIND_LABELS, formatDateTime, formatNumber, localInputToIso } from "@/lib/format";
import { EventStatusBadge } from "@/components/StatusBadge";
import { ConfirmModal } from "@/components/ConfirmModal";
import { ErrorAlert } from "@/components/ErrorAlert";
import { SimBadge } from "@/components/SimBadge";

type Dialog =
  | { kind: "none" }
  | { kind: "open" }
  | { kind: "close" }
  | { kind: "postpone" }
  | { kind: "cancel" }
  | { kind: "commit"; ev: EventVenueOut }
  | { kind: "draw"; ev: EventVenueOut; run: AllocationRunOut }
  | { kind: "approveCapacity"; ev: EventVenueOut }
  | { kind: "decide"; action: SensitiveActionOut; decision: "approve" | "reject" };

export default function EventDetailPage() {
  const params = useParams<{ id: string }>();
  const id = params.id;
  const router = useRouter();

  const [event, setEvent] = useState<EventOut | null>(null);
  const [actions, setActions] = useState<SensitiveActionOut[] | null>(null);
  const [actionsError, setActionsError] = useState<unknown>(null);
  const [runs, setRuns] = useState<Record<string, AllocationRunOut[]>>({});
  const [error, setError] = useState<unknown>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [dialog, setDialog] = useState<Dialog>({ kind: "none" });
  const [busy, setBusy] = useState(false);
  const [dialogError, setDialogError] = useState<unknown>(null);

  // Postpone / cancel / draw form state
  const [newStartsAt, setNewStartsAt] = useState("");
  const [reason, setReason] = useState("");
  const [cancelConfirmText, setCancelConfirmText] = useState("");
  const [entropy, setEntropy] = useState("");

  const loadActions = useCallback(async () => {
    try {
      setActions(await api.listSensitiveActions(id));
      setActionsError(null);
    } catch (e) {
      setActionsError(e);
    }
  }, [id]);

  const load = useCallback(async () => {
    try {
      const ev = await api.getEvent(id);
      setEvent(ev);
      const entries = await Promise.all(
        ev.venues.map(async (v) => {
          try {
            return [v.event_venue_id, await api.listAllocationRuns(v.event_venue_id)] as const;
          } catch {
            return [v.event_venue_id, []] as const;
          }
        }),
      );
      setRuns(Object.fromEntries(entries));
    } catch (e) {
      setError(e);
    }
    void loadActions();
  }, [id, loadActions]);

  useEffect(() => {
    void load();
  }, [load]);

  const closeDialog = useCallback(() => {
    setDialog({ kind: "none" });
    setDialogError(null);
    setReason("");
    setNewStartsAt("");
    setCancelConfirmText("");
    setEntropy("");
  }, []);

  async function runAction(fn: () => Promise<unknown>, successMsg: string, after?: (r: unknown) => void) {
    setBusy(true);
    setDialogError(null);
    try {
      const r = await fn();
      closeDialog();
      setNotice(successMsg);
      after?.(r);
      await load();
    } catch (e) {
      setDialogError(e);
    } finally {
      setBusy(false);
    }
  }

  if (error) return <ErrorAlert error={error} />;
  if (!event) return <p className="muted">Chargement…</p>;

  const s = event.status;
  const canOpen = s === "draft";
  const canClose = s === "registration_open";
  const canCommit = s === "registration_open";
  const canDraw = s === "registration_closed";
  const isFinal = s === "cancelled" || s === "completed";
  const proposedCount = event.venues.filter((v) => v.capacity_status !== "approved").length;

  return (
    <>
      <p className="small">
        <Link href="/events">← Événements</Link>
      </p>
      <div className="row between">
        <h1>{event.title}</h1>
        <EventStatusBadge status={s} />
      </div>
      <div className="row">
        <Link className="btn secondary" href={`/events/${event.id}/dashboard`}>
          Tableau de bord
        </Link>
        <Link className="btn secondary" href={`/events/${event.id}/live`}>
          Régie du direct
        </Link>
      </div>
      {notice && (
        <div className="alert success" role="status">
          {notice}
        </div>
      )}
      {event.status_reason && (s === "cancelled" || s === "postponed") && (
        <div className="alert" role="note">
          Motif : {event.status_reason}
        </div>
      )}

      <section className="card">
        <div className="grid-2">
          <div>
            <div className="muted small">Début</div>
            <div>{formatDateTime(event.starts_at)}</div>
          </div>
          <div>
            <div className="muted small">Clôture des inscriptions</div>
            <div>{formatDateTime(event.registration_closes_at)}</div>
          </div>
          <div>
            <div className="muted small">Délai de confirmation</div>
            <div>{event.confirmation_window_hours} h</div>
          </div>
          <div>
            <div className="muted small">Taille max. d&apos;un groupe</div>
            <div>{event.max_party_size}</div>
          </div>
          <div>
            <div className="muted small">Participation à distance</div>
            <div>{event.remote_participation_enabled ? "Activée" : "Désactivée"}</div>
          </div>
        </div>
        {event.description && <p style={{ whiteSpace: "pre-wrap" }}>{event.description}</p>}

        <div className="row" style={{ marginTop: "var(--nf-space-4)" }}>
          <button disabled={!canOpen || event.venues.length === 0} onClick={() => setDialog({ kind: "open" })}>
            Ouvrir les inscriptions
          </button>
          <button className="secondary" disabled={!canClose} onClick={() => setDialog({ kind: "close" })}>
            Clôturer les inscriptions
          </button>
          <button className="accent" disabled={isFinal} onClick={() => setDialog({ kind: "postpone" })}>
            Demander un report
          </button>
          <button className="danger" disabled={isFinal} onClick={() => setDialog({ kind: "cancel" })}>
            Demander l&apos;annulation
          </button>
        </div>
        {canOpen && event.venues.length === 0 && (
          <p className="muted small">Ajoutez au moins un lieu avant d&apos;ouvrir les inscriptions.</p>
        )}
        {canOpen && proposedCount > 0 && (
          <p className="small" style={{ color: "var(--nf-danger)" }}>
            {proposedCount} lieu(x) avec une capacité encore proposée : les demandes de place y seront refusées tant que
            le gestionnaire du lieu ne l&apos;a pas approuvée.
          </p>
        )}
        <p className="muted small">
          Report et annulation exigent la validation d&apos;un second organisateur (principe des quatre yeux). Les
          participants sont ensuite informés par SMS <SimBadge /> et notification dans l&apos;application.
        </p>
      </section>

      <PendingActionsPanel
        actions={actions}
        error={actionsError}
        onDecide={(action, decision) => setDialog({ kind: "decide", action, decision })}
      />

      <SessionsPanel event={event} editable={s === "draft" || s === "registration_open"} onAdded={load} />

      <h2>Lieux et capacités</h2>
      {event.venues.length === 0 && <p className="muted">Aucun lieu rattaché.</p>}
      {event.venues.map((ev) => (
        <EventVenueCard
          key={ev.event_venue_id}
          ev={ev}
          session={event.sessions.find((x) => x.id === ev.session_id) ?? null}
          onQuotaChanged={load}
          runs={runs[ev.event_venue_id] ?? []}
          canCommit={canCommit}
          canDraw={canDraw}
          onApproveCapacity={() => setDialog({ kind: "approveCapacity", ev })}
          onCommit={() => setDialog({ kind: "commit", ev })}
          onDraw={(run) => setDialog({ kind: "draw", ev, run })}
        />
      ))}

      {(s === "draft" || s === "registration_open") && <AddVenueForm eventId={event.id} sessions={event.sessions} onAdded={load} />}

      {/* ---------------- Dialogs ---------------- */}
      <ConfirmModal
        open={dialog.kind === "open"}
        title="Ouvrir les inscriptions ?"
        confirmLabel="Ouvrir"
        busy={busy}
        onCancel={closeDialog}
        onConfirm={() => runAction(() => api.openRegistration(event.id), "Inscriptions ouvertes.")}
      >
        <ErrorAlert error={dialogError} />
        <p>
          Les fidèles pourront demander une place sur site ou s&apos;inscrire pour le direct. Les règles d&apos;attribution
          (quotas, délai de confirmation, taille des groupes) seront alors figées.
        </p>
        <p className="small">
          Pensez à engager la graine du tirage pour chaque lieu pendant la période d&apos;inscription : elle est requise
          pour clôturer.
        </p>
      </ConfirmModal>

      <ConfirmModal
        open={dialog.kind === "close"}
        title="Clôturer les inscriptions ?"
        confirmLabel="Clôturer"
        busy={busy}
        onCancel={closeDialog}
        onConfirm={() => runAction(() => api.closeRegistration(event.id), "Inscriptions clôturées.")}
      >
        <ErrorAlert error={dialogError} />
        <p>Plus aucune nouvelle demande ne sera acceptée. Le tirage au sort pourra ensuite être effectué par lieu.</p>
      </ConfirmModal>

      <ConfirmModal
        open={dialog.kind === "postpone"}
        title="Demander le report de l'événement"
        confirmLabel="Soumettre la demande"
        busy={busy}
        confirmDisabled={!newStartsAt || reason.trim().length < 5}
        onCancel={closeDialog}
        onConfirm={() =>
          runAction(
            () => api.postponeEvent(event.id, localInputToIso(newStartsAt), reason.trim()),
            "Demande de report enregistrée : elle doit être approuvée par un second organisateur.",
          )
        }
      >
        <ErrorAlert error={dialogError} />
        <label>
          Nouvelle date de début
          <input type="datetime-local" value={newStartsAt} onChange={(e) => setNewStartsAt(e.target.value)} />
        </label>
        <label>
          Motif (communiqué aux participants)
          <textarea rows={3} value={reason} onChange={(e) => setReason(e.target.value)} />
        </label>
        <p className="small muted">Le report ne prend effet qu&apos;après approbation par un autre organisateur.</p>
      </ConfirmModal>

      <ConfirmModal
        open={dialog.kind === "cancel"}
        title="Demander l'annulation de l'événement ?"
        confirmLabel="Soumettre la demande"
        cancelLabel="Retour"
        danger
        busy={busy}
        confirmDisabled={reason.trim().length < 5 || cancelConfirmText.trim().toUpperCase() !== "ANNULER"}
        onCancel={closeDialog}
        onConfirm={() =>
          runAction(
            () => api.cancelEvent(event.id, reason.trim()),
            "Demande d'annulation enregistrée : elle doit être approuvée par un second organisateur.",
          )
        }
      >
        <ErrorAlert error={dialogError} />
        <p>
          Une fois approuvée par un second organisateur, l&apos;annulation est irréversible : toutes les demandes et tous
          les billets seront annulés, et les participants notifiés.
        </p>
        <label>
          Motif (communiqué aux participants)
          <textarea rows={3} value={reason} onChange={(e) => setReason(e.target.value)} />
        </label>
        <label>
          Tapez ANNULER pour confirmer
          <input value={cancelConfirmText} onChange={(e) => setCancelConfirmText(e.target.value)} />
        </label>
      </ConfirmModal>

      {dialog.kind === "decide" && (
        <ConfirmModal
          open
          title={
            dialog.decision === "approve"
              ? `Approuver : ${ACTION_LABELS[dialog.action.kind]} ?`
              : `Rejeter : ${ACTION_LABELS[dialog.action.kind]} ?`
          }
          confirmLabel={dialog.decision === "approve" ? "Approuver et exécuter" : "Rejeter la demande"}
          danger={dialog.decision === "approve" && dialog.action.kind === "cancel_event"}
          busy={busy}
          onCancel={closeDialog}
          onConfirm={() =>
            runAction(
              () =>
                dialog.decision === "approve"
                  ? api.approveSensitiveAction(dialog.action.id)
                  : api.rejectSensitiveAction(dialog.action.id),
              dialog.decision === "approve" ? "Action approuvée et exécutée." : "Demande rejetée.",
            )
          }
        >
          <ErrorAlert error={dialogError} />
          <p>
            <strong>Motif :</strong> {dialog.action.reason}
          </p>
          {dialog.action.kind === "postpone_event" && typeof dialog.action.payload.new_starts_at === "string" && (
            <p>
              <strong>Nouvelle date :</strong> {formatDateTime(dialog.action.payload.new_starts_at)}
            </p>
          )}
          {dialog.decision === "approve" && dialog.action.kind === "cancel_event" && (
            <p className="small">
              Toutes les demandes et tous les billets seront annulés et les participants notifiés. Irréversible.
            </p>
          )}
        </ConfirmModal>
      )}

      {dialog.kind === "approveCapacity" && (
        <ConfirmModal
          open
          title={`Approuver la capacité — ${dialog.ev.venue.name}`}
          confirmLabel="Approuver la capacité"
          busy={busy}
          onCancel={closeDialog}
          onConfirm={() => runAction(() => api.approveCapacity(dialog.ev.event_venue_id), "Capacité approuvée.")}
        >
          <ErrorAlert error={dialogError} />
          <p>
            Capacité proposée : <strong>{formatNumber(dialog.ev.approved_capacity)}</strong> places (maximum de sécurité
            du lieu : {formatNumber(dialog.ev.venue.max_capacity)}).
          </p>
          <p className="small muted">
            Réservé au gestionnaire du lieu (équipe locale responsable). Je confirme que cette jauge respecte les
            contraintes de sécurité (issues de secours, sanitaires, accessibilité).
          </p>
        </ConfirmModal>
      )}

      {dialog.kind === "commit" && (
        <ConfirmModal
          open
          title={`Engager la graine — ${dialog.ev.venue.name}`}
          confirmLabel="Engager la graine"
          busy={busy}
          onCancel={closeDialog}
          onConfirm={() =>
            runAction(
              () => api.commitAllocation(dialog.ev.event_venue_id),
              "Graine engagée : son empreinte est publiée dans l'audit du tirage.",
            )
          }
        >
          <ErrorAlert error={dialogError} />
          <p className="small">
            Le serveur génère une graine secrète et publie uniquement son empreinte SHA-256. Personne ne peut ensuite
            choisir la graine en fonction des inscrits. La graine sera révélée au moment du tirage, après clôture.
          </p>
        </ConfirmModal>
      )}

      {dialog.kind === "draw" && (
        <ConfirmModal
          open
          title={`Tirage au sort — ${dialog.ev.venue.name}`}
          confirmLabel="Effectuer le tirage"
          busy={busy}
          onCancel={closeDialog}
          onConfirm={() =>
            runAction(
              () => api.drawAllocation(dialog.run.id, entropy),
              "Tirage effectué.",
              () => router.push(`/allocation-runs/${dialog.run.id}`),
            )
          }
        >
          <ErrorAlert error={dialogError} />
          <p className="small">Empreinte engagée :</p>
          <code>{dialog.run.seed_hash}</code>
          <label>
            Entropie publique (optionnelle)
            <input
              value={entropy}
              onChange={(e) => setEntropy(e.target.value)}
              placeholder="ex. résultat d'un tirage public annoncé à l'avance"
            />
          </label>
          <p className="small muted">
            Valeur annoncée publiquement à l&apos;avance et lue en direct ; elle est mélangée à la graine
            (final_seed = sha256(graine + &quot;:&quot; + entropie)) pour qu&apos;aucune partie ne contrôle seule le
            résultat.
          </p>
        </ConfirmModal>
      )}
    </>
  );
}

const ACTION_LABELS: Record<SensitiveActionOut["kind"], string> = {
  cancel_event: "annulation de l'événement",
  postpone_event: "report de l'événement",
};

const ACTION_STATUS_LABELS: Record<SensitiveActionOut["status"], string> = {
  pending: "En attente",
  executed: "Exécutée",
  rejected: "Rejetée",
};

function PendingActionsPanel({
  actions,
  error,
  onDecide,
}: {
  actions: SensitiveActionOut[] | null;
  error: unknown;
  onDecide: (a: SensitiveActionOut, d: "approve" | "reject") => void;
}) {
  const { me } = useAuth();
  if (!error && (!actions || actions.length === 0)) return null;
  const pending = actions?.filter((a) => a.status === "pending") ?? [];
  const decided = actions?.filter((a) => a.status !== "pending") ?? [];

  return (
    <section className="card" aria-labelledby="pending-actions-title">
      <h2 id="pending-actions-title">Actions sensibles en attente ({pending.length})</h2>
      <ErrorAlert error={error} />
      {pending.length === 0 && <p className="muted small">Aucune action en attente.</p>}
      {pending.length > 0 && (
        <table>
          <thead>
            <tr>
              <th>Action</th>
              <th>Motif</th>
              <th>Demandée le</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {pending.map((a) => {
              const mine = me?.id === a.requested_by;
              return (
                <tr key={a.id}>
                  <td>
                    {ACTION_LABELS[a.kind]}
                    {a.kind === "postpone_event" && typeof a.payload.new_starts_at === "string" && (
                      <div className="small muted">→ {formatDateTime(a.payload.new_starts_at)}</div>
                    )}
                  </td>
                  <td>{a.reason}</td>
                  <td>
                    {formatDateTime(a.created_at)}
                    {mine && <div className="small muted">par vous</div>}
                  </td>
                  <td>
                    <div className="row">
                      <button
                        disabled={mine}
                        title={mine ? "Un second organisateur, différent du demandeur, doit approuver." : undefined}
                        onClick={() => onDecide(a, "approve")}
                      >
                        Approuver
                      </button>
                      <button className="secondary" onClick={() => onDecide(a, "reject")}>
                        {mine ? "Retirer" : "Rejeter"}
                      </button>
                    </div>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      )}
      {decided.length > 0 && (
        <details style={{ marginTop: "var(--nf-space-3)" }}>
          <summary className="small">Historique ({decided.length})</summary>
          <ul className="small">
            {decided.map((a) => (
              <li key={a.id}>
                {formatDateTime(a.created_at)} — {ACTION_LABELS[a.kind]} — {ACTION_STATUS_LABELS[a.status]} — «{" "}
                {a.reason} »
              </li>
            ))}
          </ul>
        </details>
      )}
    </section>
  );
}

function SessionsPanel({
  event,
  editable,
  onAdded,
}: {
  event: EventOut;
  editable: boolean;
  onAdded: () => Promise<void>;
}) {
  const [label, setLabel] = useState("");
  const [start, setStart] = useState("");
  const [end, setEnd] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.addSession(event.id, {
        label: label.trim(),
        starts_at: localInputToIso(start),
        ends_at: end ? localInputToIso(end) : null,
      });
      setLabel("");
      setStart("");
      setEnd("");
      await onAdded();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  if (!editable && event.sessions.length === 0) return null;
  return (
    <section className="card stack" aria-labelledby="sessions-title">
      <h2 id="sessions-title">Séances</h2>
      <p className="muted small">
        Un événement sur plusieurs dates : chaque lieu est rattaché à une séance, avec sa propre capacité. Sans séance,
        le lieu suit l&apos;horaire de l&apos;événement. Une personne ne fait qu&apos;une demande par événement.
      </p>
      {event.sessions.length > 0 && (
        <table>
          <thead>
            <tr>
              <th>Séance</th>
              <th>Début</th>
              <th>Fin</th>
            </tr>
          </thead>
          <tbody>
            {event.sessions.map((x) => (
              <tr key={x.id}>
                <td>{x.label}</td>
                <td>{formatDateTime(x.starts_at)}</td>
                <td>{x.ends_at ? formatDateTime(x.ends_at) : "—"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {editable && (
        <form className="stack" onSubmit={onSubmit}>
          <ErrorAlert error={error} />
          <div className="grid-2">
            <label>
              Nom de la séance
              <input value={label} onChange={(e) => setLabel(e.target.value)} placeholder="Vendredi soir" required />
            </label>
            <label>
              Début
              <input type="datetime-local" value={start} onChange={(e) => setStart(e.target.value)} required />
            </label>
            <label>
              Fin (facultatif)
              <input type="datetime-local" value={end} onChange={(e) => setEnd(e.target.value)} />
            </label>
          </div>
          <div>
            <button type="submit" disabled={busy || label.trim().length < 2 || !start}>
              {busy ? "Ajout…" : "Ajouter la séance"}
            </button>
          </div>
        </form>
      )}
    </section>
  );
}

function QuotaTransferForm({ ev, onDone }: { ev: EventVenueOut; onDone: () => Promise<void> }) {
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [seats, setSeats] = useState(1);
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [done, setDone] = useState<string | null>(null);
  const [transferKey, setTransferKey] = useState(() => crypto.randomUUID());
  const source = ev.categories.find((c) => c.code === from);
  const free = source ? source.quota_seats - source.held_seats : 0;

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setDone(null);
    try {
      // One key per submitted form: a network retry of this click cannot move the seats twice.
      await api.transferQuota(
        ev.event_venue_id,
        { from_code: from, to_code: to, seats, reason: reason.trim() },
        transferKey,
      );
      setTransferKey(crypto.randomUUID());
      setDone(`${seats} place(s) transférée(s). La liste d'attente de « ${to} » a été servie.`);
      setReason("");
      await onDone();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <details style={{ marginTop: "var(--nf-space-4)" }}>
      <summary>Redistribuer des places entre catégories</summary>
      <form className="stack" onSubmit={onSubmit} style={{ marginTop: "var(--nf-space-3)" }}>
        <p className="muted small">
          Seules les places non attribuées peuvent changer de catégorie. La capacité du lieu ne change pas, et les
          personnes en attente dans la catégorie qui reçoit les places se voient proposer une place dans l&apos;ordre
          du tirage. L&apos;opération est inscrite au journal d&apos;audit avec son motif.
        </p>
        <ErrorAlert error={error} />
        {done && (
          <div className="alert success" role="status">
            {done}
          </div>
        )}
        <div className="grid-2">
          <label>
            De
            <select value={from} onChange={(e) => setFrom(e.target.value)} required>
              <option value="">— Choisir —</option>
              {ev.categories.map((c) => (
                <option key={c.id} value={c.code}>
                  {c.name} ({formatNumber(c.quota_seats - c.held_seats)} libres)
                </option>
              ))}
            </select>
          </label>
          <label>
            Vers
            <select value={to} onChange={(e) => setTo(e.target.value)} required>
              <option value="">— Choisir —</option>
              {ev.categories
                .filter((c) => c.code !== from)
                .map((c) => (
                  <option key={c.id} value={c.code}>
                    {c.name}
                  </option>
                ))}
            </select>
          </label>
          <label>
            Nombre de places
            <input
              type="number"
              min={1}
              max={Math.max(free, 1)}
              value={seats}
              onChange={(e) => setSeats(Number(e.target.value))}
              required
            />
          </label>
          <label>
            Motif (journal d&apos;audit)
            <input value={reason} onChange={(e) => setReason(e.target.value)} minLength={5} required />
          </label>
        </div>
        <div>
          <button type="submit" disabled={busy || !from || !to || seats < 1 || seats > free || reason.trim().length < 5}>
            {busy ? "Transfert…" : "Transférer"}
          </button>
        </div>
      </form>
    </details>
  );
}

function EventVenueCard({
  ev,
  session,
  onQuotaChanged,
  runs,
  canCommit,
  canDraw,
  onApproveCapacity,
  onCommit,
  onDraw,
}: {
  ev: EventVenueOut;
  session: EventSessionOut | null;
  onQuotaChanged: () => Promise<void>;
  runs: AllocationRunOut[];
  canCommit: boolean;
  canDraw: boolean;
  onApproveCapacity: () => void;
  onCommit: () => void;
  onDraw: (run: AllocationRunOut) => void;
}) {
  const quotaTotal = ev.categories.reduce((acc, c) => acc + c.quota_seats, 0);
  const run = runs[0] ?? null; // one run per event-venue
  const approved = ev.capacity_status === "approved";

  return (
    <section className="card">
      <div className="row between">
        <div>
          <h3 style={{ marginBottom: 0 }}>{ev.venue.name}</h3>
          <div className="muted small">
            {ev.venue.city} · {ev.venue.region} · {VENUE_KIND_LABELS[ev.venue.kind] ?? ev.venue.kind}
            {session && (
              <>
                {" "}
                · <strong>{session.label}</strong> ({formatDateTime(session.starts_at)})
              </>
            )}
          </div>
          <div style={{ marginTop: 4 }}>
            <span className={`badge ${approved ? "ok" : "warn"}`}>
              {approved ? "Capacité approuvée" : "Capacité proposée"}
            </span>{" "}
            {run && (
              <span className={`badge ${run.status === "drawn" ? "ok" : ""}`}>
                {run.status === "drawn" ? "Tirage effectué" : "Graine engagée"}
              </span>
            )}
          </div>
        </div>
        <div className="row">
          {!approved && (
            <button className="accent" onClick={onApproveCapacity} title="Réservé au gestionnaire du lieu">
              Approuver la capacité
            </button>
          )}
          <Link className="btn secondary" href={`/event-venues/${ev.event_venue_id}/occupancy`}>
            Occupation
          </Link>
          {run && (
            <Link className="btn secondary" href={`/allocation-runs/${run.id}`}>
              Audit du tirage
            </Link>
          )}
          {!run && (
            <button disabled={!canCommit} onClick={onCommit} title="Pendant la période d'inscription">
              Engager la graine
            </button>
          )}
          {run && run.status === "committed" && (
            <button disabled={!canDraw} onClick={() => onDraw(run)} title="Après clôture des inscriptions">
              Effectuer le tirage
            </button>
          )}
        </div>
      </div>
      <div className="stats" style={{ marginTop: "var(--nf-space-4)" }}>
        <div className="stat">
          <div className="value">{formatNumber(ev.approved_capacity)}</div>
          <div className="label">{approved ? "Capacité approuvée" : "Capacité proposée"}</div>
        </div>
        <div className="stat">
          <div className="value">{formatNumber(ev.venue.max_capacity)}</div>
          <div className="label">Maximum de sécurité du lieu</div>
        </div>
        <div className="stat">
          <div className="value">{formatNumber(ev.held_seats)}</div>
          <div className="label">Places attribuées (tenues)</div>
        </div>
        <div className="stat">
          <div className="value">{formatNumber(quotaTotal)}</div>
          <div className="label">Total des quotas</div>
        </div>
      </div>
      {ev.categories.length > 0 && (
        <table style={{ marginTop: "var(--nf-space-4)" }}>
          <thead>
            <tr>
              <th>Code</th>
              <th>Catégorie</th>
              <th>Priorité</th>
              <th>Quota</th>
              <th>Tenues</th>
            </tr>
          </thead>
          <tbody>
            {[...ev.categories]
              .sort((a, b) => a.priority - b.priority || a.code.localeCompare(b.code))
              .map((c) => (
                <tr key={c.id}>
                  <td>
                    <code>{c.code}</code>
                  </td>
                  <td>{c.name}</td>
                  <td>{c.priority}</td>
                  <td>{formatNumber(c.quota_seats)}</td>
                  <td>{formatNumber(c.held_seats)}</td>
                </tr>
              ))}
          </tbody>
        </table>
      )}
      {ev.categories.length > 1 && <QuotaTransferForm ev={ev} onDone={onQuotaChanged} />}
    </section>
  );
}


interface CategoryDraft {
  code: string;
  name: string;
  quota_seats: number;
  priority: number;
}

function AddVenueForm({
  eventId,
  sessions,
  onAdded,
}: {
  eventId: string;
  sessions: EventSessionOut[];
  onAdded: () => Promise<void>;
}) {
  const [venues, setVenues] = useState<VenueOut[]>([]);
  const [venueId, setVenueId] = useState("");
  const [sessionId, setSessionId] = useState("");
  const [capacity, setCapacity] = useState(0);
  const [cats, setCats] = useState<CategoryDraft[]>([
    { code: "accessibility", name: "Accessibilité (PMR)", quota_seats: 0, priority: 10 },
    { code: "general", name: "Grand public", quota_seats: 0, priority: 100 },
  ]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    // Default status filter server-side is "approved".
    api.listVenues().then(setVenues).catch(setError);
  }, []);

  const selected = venues.find((v) => v.id === venueId);
  const quotaSum = cats.reduce((a, c) => a + (Number.isFinite(c.quota_seats) ? c.quota_seats : 0), 0);
  const overMax = selected != null && capacity > selected.max_capacity;
  const overQuota = quotaSum > capacity;

  function updateCat(i: number, patch: Partial<CategoryDraft>) {
    setCats((prev) => prev.map((c, j) => (j === i ? { ...c, ...patch } : c)));
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (overMax || overQuota) return;
    setBusy(true);
    setError(null);
    try {
      await api.addEventVenue(eventId, {
        venue_id: venueId,
        session_id: sessionId || null,
        approved_capacity: capacity,
        categories: cats
          .filter((c) => c.code.trim())
          .map((c) => ({ code: c.code.trim(), name: c.name.trim(), quota_seats: c.quota_seats, priority: c.priority })),
      });
      setVenueId("");
      setCapacity(0);
      await onAdded();
    } catch (err) {
      setError(err);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form className="card stack" onSubmit={onSubmit}>
      <h2>Rattacher un lieu</h2>
      <p className="muted small">
        La capacité saisie est une <strong>proposition</strong> : elle doit être approuvée par le gestionnaire du lieu.
        Une catégorie <code>general</code> est utilisée par défaut pour les demandes sans catégorie.
      </p>
      <ErrorAlert error={error} />
      <div className="grid-2">
        <label>
          Lieu (validés uniquement)
          <select value={venueId} onChange={(e) => setVenueId(e.target.value)} required>
            <option value="">— Choisir —</option>
            {venues.map((v) => (
              <option key={v.id} value={v.id}>
                {v.name} ({v.city}) — max {v.max_capacity}
              </option>
            ))}
          </select>
        </label>
        {sessions.length > 0 && (
          <label>
            Séance
            <select value={sessionId} onChange={(e) => setSessionId(e.target.value)}>
              <option value="">Horaire de l&apos;événement</option>
              {sessions.map((x) => (
                <option key={x.id} value={x.id}>
                  {x.label} ({formatDateTime(x.starts_at)})
                </option>
              ))}
            </select>
          </label>
        )}
        <label>
          Capacité proposée
          <input type="number" min={1} value={capacity} onChange={(e) => setCapacity(Number(e.target.value))} required />
        </label>
      </div>
      {overMax && (
        <div className="alert error">La capacité dépasse le maximum déclaré du lieu ({selected?.max_capacity}).</div>
      )}

      <h3>Catégories et quotas</h3>
      <p className="muted small">Priorité croissante : les catégories de plus faible priorité sont tirées en premier.</p>
      {cats.map((c, i) => (
        <div className="row" key={i}>
          <input
            aria-label="Code"
            placeholder="code"
            value={c.code}
            onChange={(e) => updateCat(i, { code: e.target.value })}
            style={{ width: 140 }}
          />
          <input
            aria-label="Nom"
            placeholder="Nom"
            value={c.name}
            onChange={(e) => updateCat(i, { name: e.target.value })}
            style={{ flex: 1 }}
          />
          <input
            aria-label="Quota"
            type="number"
            min={0}
            value={c.quota_seats}
            onChange={(e) => updateCat(i, { quota_seats: Number(e.target.value) })}
            style={{ width: 110 }}
          />
          <input
            aria-label="Priorité"
            type="number"
            min={0}
            value={c.priority}
            onChange={(e) => updateCat(i, { priority: Number(e.target.value) })}
            style={{ width: 90 }}
          />
          <button type="button" className="secondary" onClick={() => setCats((p) => p.filter((_, j) => j !== i))}>
            Retirer
          </button>
        </div>
      ))}
      <div className="row">
        <button
          type="button"
          className="secondary"
          onClick={() => setCats((p) => [...p, { code: "", name: "", quota_seats: 0, priority: 100 }])}
        >
          + Catégorie
        </button>
        <span className={`small ${overQuota ? "" : "muted"}`} style={overQuota ? { color: "var(--nf-danger)" } : {}}>
          Total quotas : {formatNumber(quotaSum)} / {formatNumber(capacity)}
          {overQuota ? " — dépasse la capacité" : ""}
        </span>
      </div>
      <div>
        <button type="submit" disabled={busy || !venueId || capacity <= 0 || overMax || overQuota}>
          {busy ? "Ajout…" : "Rattacher le lieu"}
        </button>
      </div>
    </form>
  );
}
