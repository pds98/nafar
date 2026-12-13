"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { api, type EventSummary } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { EventStatusBadge } from "@/components/StatusBadge";
import { ErrorAlert } from "@/components/ErrorAlert";

export default function EventsPage() {
  const [events, setEvents] = useState<EventSummary[] | null>(null);
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    api
      .listEvents()
      .then((list) => setEvents([...list].sort((a, b) => a.starts_at.localeCompare(b.starts_at))))
      .catch(setError);
  }, []);

  return (
    <>
      <div className="row between">
        <h1>Événements</h1>
        <Link className="btn" href="/events/new">
          Créer un événement
        </Link>
      </div>
      <ErrorAlert error={error} />
      <div className="card">
        {events === null && !error ? (
          <p className="muted">Chargement…</p>
        ) : events && events.length === 0 ? (
          <p className="muted">Aucun événement pour le moment.</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Titre</th>
                <th>Date</th>
                <th>Clôture des inscriptions</th>
                <th>Statut</th>
              </tr>
            </thead>
            <tbody>
              {events?.map((ev) => (
                <tr key={ev.id}>
                  <td>
                    <Link href={`/events/${ev.id}`}>{ev.title}</Link>
                  </td>
                  <td>{formatDateTime(ev.starts_at)}</td>
                  <td>{formatDateTime(ev.registration_closes_at)}</td>
                  <td>
                    <EventStatusBadge status={ev.status} />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </>
  );
}
