"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { api, type DoorStatus, type WaveOut } from "@/lib/api";
import { ErrorAlert } from "@/components/ErrorAlert";

const DOOR_LABELS: Record<DoorStatus, string> = {
  auto: "Automatique (selon les présents)",
  open: "Ouvert",
  full: "Plein",
  closed: "Portes fermées",
};

function hhmm(iso: string): string {
  return new Date(iso).toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" });
}

/** The night itself: arrival waves per gate, the door status everyone sees, the giant screen. */
export function NightControls({ eventVenueId }: { eventVenueId: string }) {
  const [waves, setWaves] = useState<WaveOut[]>([]);
  const [error, setError] = useState<unknown>(null);
  const [gate, setGate] = useState("Porte A");
  const [day, setDay] = useState("");
  const [from, setFrom] = useState("17:00");
  const [until, setUntil] = useState("17:30");
  const [capacity, setCapacity] = useState<number | "">(1000);
  const [door, setDoor] = useState<DoorStatus>("auto");
  const [message, setMessage] = useState("");
  const [doorSaved, setDoorSaved] = useState("");
  const [screening, setScreening] = useState(false);

  useEffect(() => {
    api
      .getDoor(eventVenueId)
      .then((v) => {
        setDoor(v.door_setting);
        setMessage(v.message);
        setScreening(v.screening);
      })
      .catch(setError);
  }, [eventVenueId]);

  const load = useCallback(async () => {
    try {
      setWaves(await api.waves(eventVenueId));
    } catch (e) {
      setError(e);
    }
  }, [eventVenueId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function addWave(e: FormEvent) {
    e.preventDefault();
    if (!day || capacity === "") return;
    setError(null);
    try {
      await api.addWave(eventVenueId, {
        gate,
        starts_at: new Date(`${day}T${from}`).toISOString(),
        ends_at: new Date(`${day}T${until}`).toISOString(),
        capacity,
      });
      await load();
    } catch (err) {
      setError(err);
    }
  }

  async function removeWave(id: string) {
    setError(null);
    try {
      await api.deleteWave(eventVenueId, id);
      await load();
    } catch (err) {
      setError(err);
    }
  }

  async function saveDoor(e: FormEvent) {
    e.preventDefault();
    setError(null);
    setDoorSaved("");
    try {
      const v = await api.setDoor(eventVenueId, door, message);
      setDoorSaved(`Affiché à tous : ${v.door}${v.sold_out ? " · complet" : ""}`);
    } catch (err) {
      setError(err);
    }
  }

  async function toggleScreening() {
    setError(null);
    try {
      setScreening((await api.setScreening(eventVenueId, !screening)).screening);
    } catch (err) {
      setError(err);
    }
  }

  return (
    <>
      <section className="card">
        <h2>Ce que voit le public</h2>
        <p className="muted">
          L&apos;appli affiche à tous l&apos;état des portes et le remplissage (sans aucun nom). Quand toutes les places
          sont prises, elle dit « sans billet, ne venez pas » et propose de regarder d&apos;ici ou dans un centre
          partenaire.
        </p>
        <form onSubmit={saveDoor} className="row" style={{ gap: 8, flexWrap: "wrap" }}>
          <select value={door} onChange={(e) => setDoor(e.target.value as DoorStatus)}>
            {(Object.keys(DOOR_LABELS) as DoorStatus[]).map((k) => (
              <option key={k} value={k}>
                {DOOR_LABELS[k]}
              </option>
            ))}
          </select>
          <input
            style={{ flex: 1, minWidth: 260 }}
            maxLength={280}
            placeholder="Message court (ex. : Portes fermées, regardez sur l'écran du centre de Pikine)"
            value={message}
            onChange={(e) => setMessage(e.target.value)}
          />
          <button className="btn" type="submit">
            Publier
          </button>
        </form>
        {doorSaved && <p className="muted">{doorSaved}</p>}
        <label className="row" style={{ gap: 8, marginTop: 12 }}>
          <input type="checkbox" checked={screening} onChange={() => void toggleScreening()} />
          Centre partenaire avec écran géant (listé dans « Où regarder »)
        </label>
      </section>

      <section className="card">
        <h2>Vagues d&apos;arrivée</h2>
        <p className="muted">
          Chaque groupe reçoit, à la confirmation, la première vague où il reste de la place pour tout le groupe. Les
          places de la salle restent la limite ; les vagues étalent seulement les arrivées.
        </p>
        <table>
          <thead>
            <tr>
              <th>Porte</th>
              <th>Créneau</th>
              <th>Attribuées</th>
              <th />
            </tr>
          </thead>
          <tbody>
            {waves.map((w) => (
              <tr key={w.id}>
                <td>{w.gate}</td>
                <td>
                  {new Date(w.starts_at).toLocaleDateString("fr-FR")} {hhmm(w.starts_at)} – {hhmm(w.ends_at)}
                </td>
                <td>
                  {w.assigned} / {w.capacity}
                </td>
                <td>
                  {w.assigned === 0 && (
                    <button className="btn secondary" onClick={() => void removeWave(w.id)}>
                      Retirer
                    </button>
                  )}
                </td>
              </tr>
            ))}
            {waves.length === 0 && (
              <tr>
                <td colSpan={4} className="muted">
                  Aucune vague : tout le monde peut venir dès l&apos;ouverture.
                </td>
              </tr>
            )}
          </tbody>
        </table>
        <form onSubmit={addWave} className="row" style={{ gap: 8, flexWrap: "wrap", marginTop: 12 }}>
          <input value={gate} maxLength={40} onChange={(e) => setGate(e.target.value)} aria-label="Porte" />
          <input type="date" value={day} onChange={(e) => setDay(e.target.value)} aria-label="Jour" required />
          <input type="time" value={from} onChange={(e) => setFrom(e.target.value)} aria-label="De" />
          <input type="time" value={until} onChange={(e) => setUntil(e.target.value)} aria-label="À" />
          <input
            type="number"
            min={1}
            value={capacity}
            onChange={(e) => setCapacity(e.target.value === "" ? "" : Number(e.target.value))}
            aria-label="Personnes"
          />
          <button className="btn" type="submit">
            Ajouter la vague
          </button>
        </form>
      </section>
      <ErrorAlert error={error} />
    </>
  );
}
