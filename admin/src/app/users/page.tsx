"use client";

import { useEffect, useState } from "react";
import { api, type AdminUserOut, type AdminUsersOut } from "@/lib/api";
import { formatDateTime, formatNumber } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";

const PAGE = 100;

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

/** Everyone who signed up, newest first. Only platform admins see this page; each read is logged. */
export default function UsersPage() {
  const [data, setData] = useState<AdminUsersOut | null>(null);
  const [search, setSearch] = useState("");
  const [query, setQuery] = useState("");
  const [includeDemo, setIncludeDemo] = useState(false);
  const [offset, setOffset] = useState(0);
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    let alive = true;
    setError(null);
    api
      .listUsers({ q: query, includeDemo, limit: PAGE, offset })
      .then((d) => alive && setData(d))
      .catch((e) => alive && setError(e));
    return () => {
      alive = false;
    };
  }, [query, includeDemo, offset]);

  return (
    <>
      <h1>Inscrits</h1>
      <p className="muted small">
        Toutes les personnes inscrites, de la plus récente à la plus ancienne. Ces données sont personnelles :
        ne les partagez pas. Chaque consultation est notée dans le journal.
      </p>
      <ErrorAlert error={error} />
      {data && (
        <div className="stats">
          <div className="stat">
            <div className="value">{formatNumber(data.total)}</div>
            <div className="label">Inscrits au total</div>
          </div>
          <div className="stat">
            <div className="value">{formatNumber(data.last_24h)}</div>
            <div className="label">Ces dernières 24 h</div>
          </div>
          <div className="stat">
            <div className="value">{formatNumber(data.last_7d)}</div>
            <div className="label">Ces 7 derniers jours</div>
          </div>
        </div>
      )}
      <section className="card">
        <form
          className="row"
          onSubmit={(e) => {
            e.preventDefault();
            setOffset(0);
            setQuery(search.trim());
          }}
        >
          <input
            type="search"
            aria-label="Rechercher"
            placeholder="Nom, téléphone ou e-mail"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
          <button type="submit">Rechercher</button>
          <label className="small">
            <input
              type="checkbox"
              checked={includeDemo}
              onChange={(e) => {
                setOffset(0);
                setIncludeDemo(e.target.checked);
              }}
            />{" "}
            Montrer les comptes de démo
          </label>
        </form>
        {data === null ? (
          <p className="muted">Chargement…</p>
        ) : data.items.length === 0 ? (
          <p className="muted">Personne ne correspond.</p>
        ) : (
          <>
            <p className="muted small">
              {formatNumber(data.matching)} personne{data.matching > 1 ? "s" : ""}
              {query ? ` pour « ${query} »` : ""}
            </p>
            <div style={{ overflowX: "auto" }}>
              <table>
                <thead>
                  <tr>
                    <th>Inscrit le</th>
                    <th>Nom</th>
                    <th>Téléphone</th>
                    <th>E-mail</th>
                    <th>Lieu</th>
                    <th>Langue</th>
                    <th>Rôles</th>
                  </tr>
                </thead>
                <tbody>
                  {data.items.map((u) => (
                    <UserRow key={u.id} u={u} />
                  ))}
                </tbody>
              </table>
            </div>
            <div className="row">
              <button type="button" disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - PAGE))}>
                Précédents
              </button>
              <button
                type="button"
                disabled={offset + PAGE >= data.matching}
                onClick={() => setOffset(offset + PAGE)}
              >
                Suivants
              </button>
            </div>
          </>
        )}
      </section>
    </>
  );
}

function UserRow({ u }: { u: AdminUserOut }) {
  const place = [u.region, u.country].filter(Boolean).join(", ");
  return (
    <tr>
      <td>{formatDateTime(u.created_at)}</td>
      <td>
        {u.full_name}
        {u.demo && <span className="badge simulated"> démo</span>}
        {!u.is_active && <span className="badge bad"> désactivé</span>}
        {u.created_via_assisted && <span className="badge"> inscription assistée</span>}
      </td>
      <td>
        {u.phone ?? "—"}
        {u.phone && u.phone_verified && <span className="badge ok"> vérifié</span>}
      </td>
      <td>{u.email ?? "—"}</td>
      <td>{place || "—"}</td>
      <td>{LANGS[u.preferred_language] ?? u.preferred_language}</td>
      <td>{u.roles.map((r) => ROLE_LABELS[r.role] ?? r.role).join(", ") || "—"}</td>
    </tr>
  );
}
