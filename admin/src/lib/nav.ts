/** Every area of the console, in one place: the menu, the command bar and the voice commands use it. */

export type IconName =
  | "orbit"
  | "people"
  | "journal"
  | "calendar"
  | "pin"
  | "pulse"
  | "hand"
  | "map"
  | "play"
  | "star"
  | "scale"
  | "book"
  | "teach"
  | "chat"
  | "heart"
  | "live";

export interface NavItem {
  href: string;
  label: string;
  icon: IconName;
  group: "Pilotage" | "Événements" | "Contenus" | "Communauté";
  /** Shown only to these roles (any role if absent). */
  roles?: string[];
  /** Words that open this page by voice or in the command bar (lower case, no accents). */
  say: string[];
}

const ADMIN = "platform_admin";

export const NAV: NavItem[] = [
  { href: "/", label: "Cockpit", icon: "orbit", group: "Pilotage", say: ["cockpit", "accueil", "tableau de bord", "home", "dashboard"] },
  { href: "/users", label: "Inscrits", icon: "people", group: "Pilotage", roles: [ADMIN], say: ["inscrit", "utilisateur", "membre", "personne", "gens", "compte", "users"] },
  { href: "/lives", label: "Lives", icon: "live", group: "Pilotage", roles: [ADMIN, "committee"], say: ["live", "lives", "les directs", "recital"] },
  { href: "/journal", label: "Journal", icon: "journal", group: "Pilotage", roles: [ADMIN, "committee", "organizer"], say: ["journal", "historique", "activite", "audit", "log"] },
  { href: "/events", label: "Événements", icon: "calendar", group: "Événements", say: ["evenement", "event", "soiree"] },
  { href: "/venues", label: "Lieux", icon: "pin", group: "Événements", say: ["lieu", "salle", "venue"] },
  { href: "/operations", label: "Opérations", icon: "pulse", group: "Événements", say: ["operation", "scan", "porte"] },
  { href: "/assisted", label: "Inscription assistée", icon: "hand", group: "Événements", say: ["assiste", "guichet"] },
  { href: "/tours", label: "Tournées", icon: "map", group: "Événements", roles: ["committee", ADMIN, "media_team"], say: ["tournee", "carte", "tour"] },
  { href: "/videos", label: "Vidéos", icon: "play", group: "Contenus", roles: ["committee", ADMIN, "media_team"], say: ["video", "clip", "replay"] },
  { href: "/talents", label: "Talents", icon: "star", group: "Contenus", roles: ["committee"], say: ["talent", "candidat", "recitant"] },
  { href: "/jury", label: "Espace juré", icon: "scale", group: "Contenus", roles: ["juror"], say: ["jury", "jure"] },
  { href: "/academy", label: "Academy", icon: "book", group: "Contenus", roles: ["committee", ADMIN], say: ["academy", "academie", "enseignant", "cours"] },
  { href: "/teaching", label: "Enseigner", icon: "teach", group: "Contenus", say: ["enseigner", "mes cours"] },
  { href: "/community", label: "Communauté", icon: "chat", group: "Communauté", roles: ["committee", ADMIN, "regional_coord"], say: ["communaute", "moderation", "signalement", "salon"] },
  { href: "/impact", label: "Impact", icon: "heart", group: "Communauté", roles: ["committee", ADMIN], say: ["impact", "daara", "don"] },
];

export function visibleNav(roles: string[]): NavItem[] {
  return NAV.filter((n) => !n.roles || roles.some((r) => n.roles?.includes(r)));
}

/** Lower case, accents removed: "Événements" -> "evenements". */
export function fold(s: string): string {
  return s
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[’']/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}
