"use client";

import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useCallback, useEffect, useState } from "react";
import { api, ApiError, type AdminUserOut, type AdminUsersOut, type Role, type RoleOut } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { formatDateTime, formatNumber } from "@/lib/format";
import { formatPhone } from "@/lib/phone";
import { ConfirmModal } from "@/components/ConfirmModal";
import { ErrorAlert } from "@/components/ErrorAlert";
import { Icon } from "@/components/Icon";
import { REFRESH_EVENT } from "@/components/Console";

const PAGE = 60;

const LANGS: Record<string, string> = { fr: "Français", en: "Anglais", ar: "Arabe", wo: "Wolof" };

const ROLE_LABELS: Record<string, string> = {
  guest: "Invité",
  listener: "Auditeur",
  reciter: "Récitant",
  guardian: "Parent",
  school_rep: "Daara",
  teacher: "Enseignant",
  juror: "Juré",
  regional_coord: "Coordination régionale",
  organizer: "Organisateur",
  venue_manager: "Lieu",
  event_staff: "Équipe sur place",
  media_team: "Équipe média",
  sponsor: "Partenaire",
  committee: "Comité",
  platform_admin: "Admin",
};

/** Platform-wide roles the admin may give from here (committee and juror need the committee). */
const GRANTABLE: Role[] = ["platform_admin", "organizer", "media_team", "teacher", "event_staff", "sponsor"];
const COMMITTEE_ONLY = new Set(["committee", "juror"]);

type Pending =
  | { kind: "suspend"; u: AdminUserOut }
  | { kind: "revoke"; u: AdminUserOut; r: RoleOut }
  | { kind: "grant"; u: AdminUserOut; role: Role }
  | { kind: "code"; u: AdminUserOut };

export default function UsersPage() {
  return (
    <Suspense fallback={<p className="muted">Chargement…</p>}>
      <Users />
    </Suspense>
  );
}

/** Everyone who signed up, newest first. Only platform admins see this page; each read is logged. */
function Users() {
  const router = useRouter();
  const params = useSearchParams();
  const urlQuery = params.get("q") ?? "";
  const { me } = useAuth();
  const [data, setData] = useState<AdminUsersOut | null>(null);
  const [search, setSearch] = useState(urlQuery);
  const [includeDemo, setIncludeDemo] = useState(false);
  const [offset, setOffset] = useState(0);
  const [error, setError] = useState<unknown>(null);
  const [open, setOpen] = useState<string | null>(null);
  const [pending, setPending] = useState<Pending | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [resetCode, setResetCode] = useState<{ name: string; code: string; expires_at: string } | null>(null);

  useEffect(() => {
    setSearch(urlQuery);
    setOffset(0);
  }, [urlQuery]);

  const load = useCallback(() => {
    setError(null);
    return api
      .listUsers({ q: urlQuery, includeDemo, limit: PAGE, offset })
      .then((d) => {
        setData(d);
        if (urlQuery && d.items.length === 1) setOpen(d.items[0].id);
      })
      .catch(setError);
  }, [urlQuery, includeDemo, offset]);

  useEffect(() => {
    void load();
    window.addEventListener(REFRESH_EVENT, load);
    return () => window.removeEventListener(REFRESH_EVENT, load);
  }, [load]);

  const confirm = async () => {
    if (!pending) return;
    setBusy(true);
    setNotice("");
    setResetCode(null);
    try {
      if (pending.kind === "code") {
        setResetCode({ name: pending.u.full_name, ...(await api.issueResetCode(pending.u.id)) });
        window.scrollTo({ top: 0, behavior: "smooth" });
      } else if (pending.kind === "suspend") {
        if (pending.u.is_active) await api.suspendUser(pending.u.id);
        else await api.reactivateUser(pending.u.id);
        setNotice(`${pending.u.full_name} : compte ${pending.u.is_active ? "suspendu" : "réactivé"}.`);
      } else if (pending.kind === "revoke" && pending.r.id) {
        await api.revokeRole(pending.r.id);
        setNotice(`Rôle « ${ROLE_LABELS[pending.r.role]} » retiré à ${pending.u.full_name}.`);
      } else if (pending.kind === "grant") {
        await api.assignRole(pending.u.id, pending.role);
        setNotice(`Rôle « ${ROLE_LABELS[pending.role]} » donné à ${pending.u.full_name}.`);
      }
      setPending(null);
      await load();
    } catch (e) {
      setPending(null);
      setError(e instanceof ApiError ? e : new Error(String(e)));
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <div className="page-head">
        <div>
          <h1>Inscrits</h1>
          <p className="muted small">
            Toutes les personnes inscrites, de la plus récente à la plus ancienne. Données personnelles : ne les partagez
            pas. Chaque consultation et chaque action sont notées dans le journal.
          </p>
        </div>
      </div>
      <ErrorAlert error={error} />
      {notice && (
        <div className="alert success" role="status">
          {notice}
        </div>
      )}
      {resetCode && (
        <div className="alert success" role="status">
          <p>
            Code de {resetCode.name} :{" "}
            <strong className="mono" dir="ltr" style={{ fontSize: "1.5rem", letterSpacing: "0.2em" }}>
              {resetCode.code}
            </strong>
          </p>
          <p className="small">
            Envoyez-le à cette personne seulement, par WhatsApp ou par téléphone. Dans l&apos;application : « Mot de passe
            oublié ? », puis « J&apos;ai déjà un code ». Valable jusqu&apos;au {formatDateTime(resetCode.expires_at)}, une seule
            fois. Il ne sera plus affiché.
          </p>
        </div>
      )}
      {data && (
        <section className="kpis">
          <div className="kpi glass accent">
            <span className="kpi-label">Inscrits au total</span>
            <span className="kpi-value">{formatNumber(data.total)}</span>
          </div>
          <div className="kpi glass">
            <span className="kpi-label">Dernières 24 h</span>
            <span className="kpi-value">{formatNumber(data.last_24h)}</span>
          </div>
          <div className="kpi glass">
            <span className="kpi-label">7 derniers jours</span>
            <span className="kpi-value">{formatNumber(data.last_7d)}</span>
          </div>
        </section>
      )}
      <section className="card glass">
        <form
          className="searchbar"
          onSubmit={(e) => {
            e.preventDefault();
            const q = search.trim();
            router.replace(q ? `/users?q=${encodeURIComponent(q)}` : "/users");
          }}
        >
          <Icon name="search" />
          <input
            type="search"
            aria-label="Rechercher"
            placeholder="Nom, téléphone ou e-mail"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
          <button type="submit">Chercher</button>
        </form>
        <label className="check small">
          <input
            type="checkbox"
            checked={includeDemo}
            onChange={(e) => {
              setOffset(0);
              setIncludeDemo(e.target.checked);
            }}
          />
          Montrer aussi les comptes de démo
        </label>

        {data === null ? (
          <p className="muted">Chargement…</p>
        ) : data.items.length === 0 ? (
          <p className="muted">Personne ne correspond.</p>
        ) : (
          <>
            <p className="muted small">
              {formatNumber(data.matching)} personne{data.matching > 1 ? "s" : ""}
              {urlQuery ? ` pour « ${urlQuery} »` : ""}
            </p>
            <ul className="user-list">
              {data.items.map((u) => (
                <UserCard
                  key={u.id}
                  u={u}
                  self={u.id === me?.id}
                  open={open === u.id}
                  onToggle={() => setOpen(open === u.id ? null : u.id)}
                  onAsk={setPending}
                />
              ))}
            </ul>
            <div className="row">
              <button className="ghost" disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - PAGE))}>
                Précédents
              </button>
              <button className="ghost" disabled={offset + PAGE >= data.matching} onClick={() => setOffset(offset + PAGE)}>
                Suivants
              </button>
            </div>
          </>
        )}
      </section>

      <ConfirmModal
        open={pending !== null}
        busy={busy}
        danger={pending?.kind === "suspend" ? !!pending.u.is_active : pending?.kind === "revoke"}
        title={
          pending?.kind === "suspend"
            ? pending.u.is_active
              ? `Suspendre ${pending.u.full_name} ?`
              : `Réactiver ${pending.u.full_name} ?`
            : pending?.kind === "revoke"
              ? `Retirer le rôle « ${ROLE_LABELS[pending.r.role]} » ?`
              : pending?.kind === "grant"
                ? `Donner le rôle « ${ROLE_LABELS[pending.role]} » ?`
                : pending?.kind === "code"
                  ? `Créer un code pour ${pending.u.full_name} ?`
                  : ""
        }
        confirmLabel={
          pending?.kind === "suspend" ? (pending.u.is_active ? "Suspendre" : "Réactiver") : pending?.kind === "revoke" ? "Retirer" : pending?.kind === "code" ? "Créer le code" : "Donner"
        }
        onConfirm={() => void confirm()}
        onCancel={() => setPending(null)}
      >
        {pending?.kind === "suspend" && pending.u.is_active && (
          <p>La personne ne pourra plus se connecter et ses sessions ouvertes sont fermées. Vous pourrez la réactiver.</p>
        )}
        {pending?.kind === "code" && (
          <p>
            Cette personne pourra choisir un nouveau mot de passe. Vérifiez d&apos;abord que c&apos;est bien elle qui vous le
            demande : celui qui a le code ouvre le compte.
          </p>
        )}
        {pending?.kind === "grant" && pending.role === "platform_admin" && (
          <p>Cette personne aura le même contrôle que vous sur toute la plateforme.</p>
        )}
        {pending && <p className="muted small">L&apos;action est notée dans le journal.</p>}
      </ConfirmModal>
    </>
  );
}

function UserCard({
  u,
  self,
  open,
  onToggle,
  onAsk,
}: {
  u: AdminUserOut;
  self: boolean;
  open: boolean;
  onToggle: () => void;
  onAsk: (p: Pending) => void;
}) {
  const [role, setRole] = useState<Role | "">("");
  const place = [u.region, u.country].filter(Boolean).join(", ");
  const isAdmin = u.roles.some((r) => r.role === "platform_admin");
  const free = GRANTABLE.filter((g) => !u.roles.some((r) => r.role === g && r.scope_type === "platform"));
  return (
    <li className={`user-card${open ? " open" : ""}${u.is_active ? "" : " off"}`}>
      <button className="user-sum" onClick={onToggle} aria-expanded={open}>
        <span className="avatar" aria-hidden="true">
          {u.full_name.trim().charAt(0).toUpperCase() || "?"}
        </span>
        <span className="grow">
          <strong>
            {u.full_name}
            {self && <span className="badge"> vous</span>}
          </strong>
          <span className="small muted">
            {u.phone ? formatPhone(u.phone) : u.email} · inscrit le {formatDateTime(u.created_at)}
          </span>
        </span>
        <span className="user-tags">
          {u.demo && <span className="badge simulated">démo</span>}
          {!u.is_active && <span className="badge bad">suspendu</span>}
          {isAdmin && <span className="badge warn">admin</span>}
        </span>
      </button>
      {open && (
        <div className="user-detail">
          <dl className="facts">
            <div>
              <dt>Téléphone</dt>
              <dd dir="ltr">
                {u.phone ? formatPhone(u.phone) : "—"} {u.phone && u.phone_verified && <span className="badge ok">vérifié</span>}
              </dd>
            </div>
            <div>
              <dt>E-mail</dt>
              <dd>{u.email ?? "—"}</dd>
            </div>
            <div>
              <dt>Lieu</dt>
              <dd>{place || "—"}</dd>
            </div>
            <div>
              <dt>Langue</dt>
              <dd>{LANGS[u.preferred_language] ?? u.preferred_language}</dd>
            </div>
            {u.created_via_assisted && (
              <div>
                <dt>Origine</dt>
                <dd>Inscription assistée</dd>
              </div>
            )}
          </dl>
          <div className="roles">
            {u.roles.map((r) => (
              <span key={r.id ?? `${r.role}${r.scope_id}`} className="role-chip">
                {ROLE_LABELS[r.role] ?? r.role}
                {r.scope_type !== "platform" && <small> · {r.scope_type}</small>}
                {!self && r.id && !COMMITTEE_ONLY.has(r.role) && (
                  <button aria-label={`Retirer ${ROLE_LABELS[r.role]}`} onClick={() => onAsk({ kind: "revoke", u, r })}>
                    <Icon name="close" size={14} />
                  </button>
                )}
              </span>
            ))}
          </div>
          {!self && !u.demo && (
            <div className="row user-actions">
              <select value={role} onChange={(e) => setRole(e.target.value as Role | "")} aria-label="Rôle à donner">
                <option value="">Donner un rôle…</option>
                {free.map((g) => (
                  <option key={g} value={g}>
                    {ROLE_LABELS[g]}
                  </option>
                ))}
              </select>
              <button disabled={!role} onClick={() => role && onAsk({ kind: "grant", u, role })}>
                Donner
              </button>
              {u.is_active && !isAdmin && !u.roles.some((r) => COMMITTEE_ONLY.has(r.role)) && (
                <button className="ghost" onClick={() => onAsk({ kind: "code", u })}>
                  Code de récupération
                </button>
              )}
              {!isAdmin && (
                <button className={u.is_active ? "danger" : ""} onClick={() => onAsk({ kind: "suspend", u })}>
                  {u.is_active ? "Suspendre" : "Réactiver"}
                </button>
              )}
            </div>
          )}
        </div>
      )}
    </li>
  );
}
