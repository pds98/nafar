"use client";

import { useEffect, useState } from "react";
import { api, type CreatorOut, type TourOut, type TourStopIn } from "@/lib/api";
import { ErrorAlert } from "@/components/ErrorAlert";

const EMPTY_STOP: TourStopIn = {
  city: "",
  region: "",
  country: "SN",
  latitude: 14.69,
  longitude: -17.44,
  visited_on: null,
  summary: "",
  talents_found: 0,
};

/** Tours on the map of the app: towns, daaras visited, voices heard. Only verified talents are named. */
export default function ToursPage() {
  const [tours, setTours] = useState<TourOut[] | null>(null);
  const [talents, setTalents] = useState<CreatorOut[]>([]);
  const [error, setError] = useState<unknown>(null);
  const [title, setTitle] = useState("");

  async function load() {
    try {
      const [t, c] = await Promise.all([api.tours(), api.verifiedCreators()]);
      setTours(t);
      setTalents(c.filter((x) => x.verified));
    } catch (e) {
      setError(e);
    }
  }

  useEffect(() => {
    void load();
  }, []);

  async function run(f: () => Promise<unknown>) {
    setError(null);
    try {
      await f();
      await load();
    } catch (e) {
      setError(e);
    }
  }

  return (
    <>
      <h1>Tournées</h1>
      <p className="muted small">
        Chaque tournée apparaît comme une carte dans l&apos;appli. Pour chaque étape : la ville, ses coordonnées, la date,
        un court récit et le nombre de voix entendues (enfants compris). Seuls les talents vérifiés, adultes, peuvent
        être nommés. Aucun classement.
      </p>
      <ErrorAlert error={error} />
      <section className="card row" style={{ gap: 8 }}>
        <input placeholder="Titre de la nouvelle tournée" value={title} onChange={(e) => setTitle(e.target.value)} />
        <button
          className="btn"
          disabled={!title.trim()}
          onClick={() => run(async () => {
            await api.createTour(title.trim(), "");
            setTitle("");
          })}
        >
          Créer
        </button>
      </section>
      {tours === null ? (
        <p className="muted">Chargement…</p>
      ) : (
        <div className="stack">
          {tours.map((t) => (
            <TourCard key={t.id} tour={t} talents={talents} run={run} />
          ))}
        </div>
      )}
    </>
  );
}

function TourCard({
  tour,
  talents,
  run,
}: {
  tour: TourOut;
  talents: CreatorOut[];
  run: (f: () => Promise<unknown>) => Promise<void>;
}) {
  const [stop, setStop] = useState<TourStopIn>(EMPTY_STOP);
  const published = tour.status === "published";
  return (
    <section className="card stack" style={{ margin: 0 }}>
      <div className="row" style={{ justifyContent: "space-between" }}>
        <strong>{tour.title}</strong>
        <span className="row" style={{ gap: 6 }}>
          <span className={`badge ${published ? "" : "warn"}`}>{published ? "Publiée" : "Brouillon"}</span>
          <button className="btn secondary" onClick={() => run(() => api.publishTour(tour.id, !published))}>
            {published ? "Retirer de l'appli" : "Publier"}
          </button>
        </span>
      </div>
      <table>
        <thead>
          <tr>
            <th>#</th>
            <th>Ville</th>
            <th>Date</th>
            <th>Voix</th>
            <th>Talents nommés</th>
            <th />
          </tr>
        </thead>
        <tbody>
          {tour.stops.map((s) => (
            <tr key={s.id}>
              <td>{s.position}</td>
              <td>
                {s.city}
                {s.region && <span className="muted small"> · {s.region}</span>}
                <div className="muted small">
                  {s.latitude.toFixed(3)}, {s.longitude.toFixed(3)}
                </div>
              </td>
              <td>{s.visited_on ?? "à venir"}</td>
              <td>{s.talents_found}</td>
              <td>
                <select
                  multiple
                  value={s.talents.map((x) => x.user_id)}
                  onChange={(e) =>
                    run(() =>
                      api.setStopTalents(
                        tour.id,
                        s.id,
                        Array.from(e.target.selectedOptions).map((o) => o.value),
                      ),
                    )
                  }
                >
                  {talents.map((c) => (
                    <option key={c.user_id} value={c.user_id}>
                      {c.display_name}
                    </option>
                  ))}
                </select>
              </td>
              <td>
                <button className="btn secondary" onClick={() => run(() => api.deleteStop(tour.id, s.id))}>
                  Retirer
                </button>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="row" style={{ gap: 8, flexWrap: "wrap" }}>
        <input placeholder="Ville" value={stop.city} onChange={(e) => setStop({ ...stop, city: e.target.value })} />
        <input placeholder="Région" value={stop.region} onChange={(e) => setStop({ ...stop, region: e.target.value })} />
        <input
          type="number"
          step="0.001"
          title="Latitude"
          value={stop.latitude}
          onChange={(e) => setStop({ ...stop, latitude: Number(e.target.value) })}
        />
        <input
          type="number"
          step="0.001"
          title="Longitude"
          value={stop.longitude}
          onChange={(e) => setStop({ ...stop, longitude: Number(e.target.value) })}
        />
        <input
          type="date"
          value={stop.visited_on ?? ""}
          onChange={(e) => setStop({ ...stop, visited_on: e.target.value || null })}
        />
        <input
          type="number"
          min={0}
          title="Voix entendues"
          value={stop.talents_found}
          onChange={(e) => setStop({ ...stop, talents_found: Number(e.target.value) })}
        />
        <input
          placeholder="Court récit de l'étape"
          value={stop.summary}
          onChange={(e) => setStop({ ...stop, summary: e.target.value })}
        />
        <button
          className="btn"
          disabled={!stop.city.trim()}
          onClick={() => run(async () => {
            await api.addStop(tour.id, { ...stop, city: stop.city.trim() });
            setStop(EMPTY_STOP);
          })}
        >
          Ajouter l&apos;étape
        </button>
      </div>
    </section>
  );
}
