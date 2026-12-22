import type { IconName } from "@/lib/nav";

type Name = IconName | "mic" | "search" | "menu" | "close" | "logout" | "sun" | "moon" | "bolt" | "arrow";

const PATHS: Record<Name, string> = {
  orbit: "M12 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0 -6 0 M3 12c0-3 4-5.5 9-5.5s9 2.5 9 5.5-4 5.5-9 5.5S3 15 3 12z",
  people: "M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8z M2 21v-1a6 6 0 0 1 12 0v1 M16 3.5a4 4 0 0 1 0 7.5 M18 14a6 6 0 0 1 4 6v1",
  journal: "M5 3h11l3 3v15H5z M9 8h6 M9 12h6 M9 16h4",
  calendar: "M4 5h16v16H4z M4 10h16 M9 3v4 M15 3v4",
  pin: "M12 21s-7-6.5-7-12a7 7 0 0 1 14 0c0 5.5-7 12-7 12z M12 9m-2.5 0a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0 -5 0",
  pulse: "M3 12h4l3-7 4 14 3-7h4",
  hand: "M7 11V5a2 2 0 0 1 4 0v5 M11 9V4a2 2 0 0 1 4 0v6 M15 8a2 2 0 0 1 4 0v6a7 7 0 0 1-7 7h-1a6 6 0 0 1-5-3l-3-5a2 2 0 0 1 3-2l1 1",
  map: "M3 6l6-3 6 3 6-3v15l-6 3-6-3-6 3z M9 3v15 M15 6v15",
  play: "M12 12m-9 0a9 9 0 1 0 18 0a9 9 0 1 0 -18 0 M10 8.5l6 3.5-6 3.5z",
  star: "M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z",
  scale: "M12 3v18 M5 21h14 M4 7h16 M7 7l-3 7a3 3 0 0 0 6 0z M17 7l-3 7a3 3 0 0 0 6 0z",
  book: "M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2z M4 19V5 M8 7h7",
  teach: "M2 9l10-5 10 5-10 5z M6 11v5c3 2 9 2 12 0v-5",
  chat: "M4 5h16v11H9l-5 4z M8 9h8 M8 12h5",
  heart: "M12 20s-8-5-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 9c0 6-8 11-8 11z",
  live: "M12 12m-2 0a2 2 0 1 0 4 0a2 2 0 1 0 -4 0 M8 16a5.5 5.5 0 0 1 0-8 M16 8a5.5 5.5 0 0 1 0 8 M5 19a10 10 0 0 1 0-14 M19 5a10 10 0 0 1 0 14",
  mic: "M12 3a3 3 0 0 1 3 3v6a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3z M5 11a7 7 0 0 0 14 0 M12 18v3",
  search: "M11 11m-7 0a7 7 0 1 0 14 0a7 7 0 1 0 -14 0 M16 16l5 5",
  menu: "M4 7h16 M4 12h16 M4 17h16",
  close: "M6 6l12 12 M18 6L6 18",
  logout: "M15 4h4v16h-4 M10 8l-4 4 4 4 M6 12h10",
  sun: "M12 12m-4 0a4 4 0 1 0 8 0a4 4 0 1 0 -8 0 M12 2v2 M12 20v2 M2 12h2 M20 12h2 M5 5l1.5 1.5 M17.5 17.5L19 19 M5 19l1.5-1.5 M17.5 6.5L19 5",
  moon: "M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z",
  bolt: "M13 2L4 14h7l-1 8 9-12h-7z",
  arrow: "M5 12h14 M13 6l6 6-6 6",
};

export function Icon({ name, size = 20 }: { name: Name; size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.7}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d={PATHS[name]} />
    </svg>
  );
}
