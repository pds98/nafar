import type { EventStatus } from "./api";

const dateFmt = new Intl.DateTimeFormat("fr-FR", {
  dateStyle: "medium",
  timeStyle: "short",
});

export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso : dateFmt.format(d);
}

export function formatNumber(n: number | null | undefined): string {
  if (n === null || n === undefined) return "—";
  return new Intl.NumberFormat("fr-FR").format(n);
}

export const EVENT_STATUS_LABELS: Record<EventStatus, string> = {
  draft: "Brouillon",
  registration_open: "Inscriptions ouvertes",
  registration_closed: "Inscriptions closes",
  allocated: "Places attribuées",
  postponed: "Reporté",
  cancelled: "Annulé",
  completed: "Terminé",
};

export function eventStatusTone(s: EventStatus): "ok" | "warn" | "bad" | "" {
  switch (s) {
    case "registration_open":
    case "allocated":
      return "ok";
    case "postponed":
    case "registration_closed":
      return "warn";
    case "cancelled":
      return "bad";
    default:
      return "";
  }
}

/** Convert a value from <input type="datetime-local"> to an ISO string (local tz). */
export function localInputToIso(v: string): string {
  return new Date(v).toISOString();
}

/** Convert an ISO string to a value usable in <input type="datetime-local">. */
export function isoToLocalInput(iso: string | null | undefined): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export const VENUE_KIND_LABELS: Record<string, string> = {
  arena: "Arène / stade",
  community_center: "Centre communautaire",
  mosque: "Mosquée",
  school: "École / daara",
  other: "Autre",
};
