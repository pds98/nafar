"use client";

import { useParams, useRouter } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { api, type AllocationRunOut as AllocationRun } from "@/lib/api";
import { formatDateTime, formatNumber } from "@/lib/format";
import { ErrorAlert } from "@/components/ErrorAlert";

/** seed_hash = lowercase hex SHA-256 of the UTF-8 seed string (nafar-lottery-v1 and v2). */
async function sha256Hex(input: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(input));
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

const OUTCOME_LABELS: Record<string, string> = {
  selected: "Sélectionné",
  waitlisted: "Liste d'attente",
};

/**
 * results_digest = sha256 of the lines "rank:application_id_hash:category_code:party_size:outcome"
 * joined with "\n", in rank order (backend/app/services/allocation.py).
 */
function digestInput(run: AllocationRun): string {
  return [...run.results]
    .sort((a, b) => a.rank - b.rank)
    .map((r) => `${r.rank}:${r.application_id_hash}:${r.category_code}:${r.party_size}:${r.outcome}`)
    .join("\n");
}

export default function AllocationRunPage() {
  const { runId } = useParams<{ runId: string }>();
  const router = useRouter();
  const [run, setRun] = useState<AllocationRun | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [check, setCheck] = useState<"pending" | "ok" | "mismatch" | "na">("na");
  const [digestCheck, setDigestCheck] = useState<"pending" | "ok" | "mismatch" | "na">("na");
  const [filter, setFilter] = useState("");

  useEffect(() => {
    api.getAllocationRun(runId).then(setRun).catch(setError);
  }, [runId]);

  useEffect(() => {
    if (!run?.seed) {
      setCheck("na");
      return;
    }
    setCheck("pending");
    sha256Hex(run.seed)
      .then((h) => setCheck(h.toLowerCase() === run.seed_hash.toLowerCase() ? "ok" : "mismatch"))
      .catch(() => setCheck("na"));
  }, [run]);

  useEffect(() => {
    if (!run?.results_digest) {
      setDigestCheck("na");
      return;
    }
    setDigestCheck("pending");
    sha256Hex(digestInput(run))
      .then((h) => setDigestCheck(h === run.results_digest!.toLowerCase() ? "ok" : "mismatch"))
      .catch(() => setDigestCheck("na"));
  }, [run]);

  const counts = useMemo(() => {
    const c: Record<string, number> = {};
    for (const r of run?.results ?? []) c[r.outcome] = (c[r.outcome] ?? 0) + 1;
    return c;
  }, [run]);

  const rows = useMemo(() => {
    const all = [...(run?.results ?? [])].sort((a, b) => a.rank - b.rank);
    const f = filter.trim().toLowerCase();
    return f ? all.filter((r) => r.application_id_hash.toLowerCase().includes(f)) : all;
  }, [run, filter]);

  function downloadJson() {
    if (!run) return;
    const blob = new Blob([JSON.stringify(run, null, 2)], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `nafar-allocation-run-${run.id}.json`;
    a.click();
    URL.revokeObjectURL(url);
  }

  if (error) return <ErrorAlert error={error} />;
  if (!run) return <p className="muted">Chargement…</p>;

  const drawn = run.status === "drawn";

  return (
    <>
      <p className="small">
        <button className="secondary" onClick={() => router.back()}>
          ← Retour
        </button>
      </p>
      <div className="row between">
        <h1>Audit du tirage au sort</h1>
        <span className={`badge ${drawn ? "ok" : "warn"}`}>{drawn ? "Tirage effectué" : "Graine engagée"}</span>
      </div>

      <section className="card">
        <table>
          <tbody>
            <tr>
              <th style={{ width: 260 }}>Identifiant du tirage</th>
              <td>
                <code>{run.id}</code>
              </td>
            </tr>
            <tr>
              <th>Lieu de l&apos;événement (event_venue_id)</th>
              <td>
                <code>{run.event_venue_id}</code>
              </td>
            </tr>
            <tr>
              <th>Version de l&apos;algorithme</th>
              <td>
                <code>{run.algorithm_version}</code>
              </td>
            </tr>
            <tr>
              <th>Statut</th>
              <td>{run.status}</td>
            </tr>
            <tr>
              <th>Engagement</th>
              <td>{formatDateTime(run.committed_at)}</td>
            </tr>
            {run.drawn_at && (
              <tr>
                <th>Tirage</th>
                <td>{formatDateTime(run.drawn_at)}</td>
              </tr>
            )}
            <tr>
              <th>Empreinte de la graine (engagement, SHA-256)</th>
              <td>
                <code>{run.seed_hash}</code>
              </td>
            </tr>
            <tr>
              <th>Graine révélée</th>
              <td>{drawn ? <code>{run.seed}</code> : <span className="muted">Révélée après le tirage</span>}</td>
            </tr>
            <tr>
              <th>Vérification locale de l&apos;empreinte</th>
              <td>
                {check === "ok" && <span className="badge ok">SHA-256(graine) = empreinte ✓</span>}
                {check === "mismatch" && (
                  <span className="badge bad">Différence détectée — signaler immédiatement à l&apos;équipe d&apos;audit</span>
                )}
                {check === "pending" && <span className="muted">Calcul…</span>}
                {check === "na" && <span className="muted">—</span>}
              </td>
            </tr>
            <tr>
              <th>Entropie publique</th>
              <td>
                {run.public_entropy ? (
                  <code>{run.public_entropy}</code>
                ) : (
                  <span className="muted">{drawn ? "Aucune (chaîne vide)" : "—"}</span>
                )}
              </td>
            </tr>
            <tr>
              <th>Places libres par catégorie au tirage (dans l&apos;ordre du tirage)</th>
              <td>
                {run.draw_quotas ? (
                  (run.draw_category_order ?? Object.keys(run.draw_quotas))
                    .map((code) => `${code} : ${run.draw_quotas?.[code] ?? 0}`)
                    .join(" · ")
                ) : (
                  <span className="muted">—</span>
                )}
              </td>
            </tr>
            <tr>
              <th>Places libres du lieu au tirage</th>
              <td>{run.draw_capacity ?? <span className="muted">—</span>}</td>
            </tr>
            <tr>
              <th>Empreinte des résultats (results_digest)</th>
              <td>{run.results_digest ? <code>{run.results_digest}</code> : <span className="muted">—</span>}</td>
            </tr>
            <tr>
              <th>Vérification locale des résultats</th>
              <td>
                {digestCheck === "ok" && <span className="badge ok">SHA-256(résultats publiés) = results_digest ✓</span>}
                {digestCheck === "mismatch" && (
                  <span className="badge bad">Différence détectée — signaler immédiatement à l&apos;équipe d&apos;audit</span>
                )}
                {digestCheck === "pending" && <span className="muted">Calcul…</span>}
                {digestCheck === "na" && <span className="muted">—</span>}
              </td>
            </tr>
          </tbody>
        </table>
        <div className="row" style={{ marginTop: "var(--nf-space-4)" }}>
          <button className="secondary" onClick={downloadJson}>
            Télécharger le journal (JSON)
          </button>
        </div>
      </section>

      <section className="card">
        <h2>Comment vérifier ce tirage</h2>
        <p className="small">
          <strong>Protocole publié par le serveur ({run.algorithm_version}) :</strong>
        </p>
        <pre className="small" style={{ whiteSpace: "pre-wrap" }}>{run.verification}</pre>
        <ol className="small">
          <li>
            Avant le tirage, l&apos;empreinte <code>seed_hash</code> a été publiée pendant les inscriptions : elle engage
            l&apos;organisateur sur une graine secrète sans la dévoiler.
          </li>
          <li>
            Après le tirage, vérifiez que <code>SHA-256(graine)</code> est identique à l&apos;empreinte publiée, par
            exemple <code>printf %s &quot;&lt;graine&gt;&quot; | sha256sum</code>.
          </li>
          <li>
            Calculez <code>final_seed = sha256(graine + &quot;:&quot; + entropie publique)</code> et rejouez l&apos;ordre
            ci-dessus catégorie par catégorie. L&apos;ordre obtenu doit être identique au tableau ci-dessous.
          </li>
          <li>
            Chaque participant retrouve sa ligne avec <code>sha256</code> de son identifiant de demande, sans que les
            données personnelles ne soient exposées. Le <code>results_digest</code> scelle l&apos;ensemble du tableau.
          </li>
        </ol>
        <p className="small muted">
          Le tirage ne tient compte d&apos;aucun critère de notoriété ou de popularité : seules l&apos;éligibilité, les
          quotas de catégorie et la graine déterminent l&apos;ordre.
        </p>
      </section>

      <section className="card">
        <div className="row between">
          <h2>Résultats ordonnés</h2>
          <div className="row small">
            {Object.entries(counts).map(([k, v]) => (
              <span key={k} className="badge">
                {OUTCOME_LABELS[k] ?? k} : {formatNumber(v)}
              </span>
            ))}
          </div>
        </div>
        {!drawn ? (
          <p className="muted">Les résultats seront disponibles une fois le tirage effectué.</p>
        ) : (
          <>
            <label style={{ maxWidth: 420, marginBottom: "var(--nf-space-3)" }}>
              Rechercher une empreinte de demande
              <input value={filter} onChange={(e) => setFilter(e.target.value)} placeholder="ex. 3fa9…" />
            </label>
            <table>
              <thead>
                <tr>
                  <th style={{ width: 80 }}>Rang</th>
                  <th>Empreinte de la demande</th>
                  <th>Catégorie</th>
                  <th style={{ width: 90 }}>Personnes</th>
                  <th style={{ width: 160 }}>Résultat</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={`${r.rank}-${r.application_id_hash}`}>
                    <td>{r.rank}</td>
                    <td>
                      <code>{r.application_id_hash}</code>
                    </td>
                    <td>
                      <code>{r.category_code}</code>
                    </td>
                    <td>{r.party_size}</td>
                    <td>
                      <span
                        className={`badge ${r.outcome === "selected" ? "ok" : "warn"}`}
                      >
                        {OUTCOME_LABELS[r.outcome] ?? r.outcome}
                      </span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </>
        )}
      </section>
    </>
  );
}
