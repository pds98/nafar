import type { EventStatus } from "@/lib/api";
import { EVENT_STATUS_LABELS, eventStatusTone } from "@/lib/format";

export function EventStatusBadge({ status }: { status: EventStatus }) {
  return <span className={`badge ${eventStatusTone(status)}`}>{EVENT_STATUS_LABELS[status] ?? status}</span>;
}
