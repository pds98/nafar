/**
 * The console's command language: what you say (or type in the command bar) becomes an intent.
 * French first, with a few English words. Nothing here deletes or blocks anything: risky actions
 * (suspending an account, removing a role) only open the right page, and a person confirms there.
 */

import { fold, type NavItem } from "./nav";

export type Intent =
  | { kind: "open"; href: string; label: string }
  | { kind: "search"; q: string }
  | { kind: "ask"; topic: "count" | "recent" | "queues" | "live" }
  | { kind: "theme"; value: "light" | "dark" }
  | { kind: "logout" }
  | { kind: "help" }
  | { kind: "refresh" }
  | { kind: "unknown" };

export const EXAMPLES = [
  "Ouvre les inscrits",
  "Combien d'inscrits ?",
  "Qui s'est inscrit dernièrement ?",
  "Cherche Djibril",
  "Qu'est-ce qui attend une validation ?",
  "Montre les vidéos",
  "Mode clair",
  "Déconnecte-moi",
];

const has = (t: string, ...words: string[]) => words.some((w) => t.includes(w));

const SEARCH = /^(?:.*?\b)?(?:cherche|recherche|trouve|retrouve|search|find|qui est|suspends?|bloque|reactive)\s+(?:moi\s+)?(?:l'|le |la |les |un |une )?(?:inscrits? |utilisateurs? |compte (?:de )?|personne )?(.+)$/;

export function parseCommand(raw: string, nav: NavItem[]): Intent {
  const t = fold(raw).replace(/[?!.,;:]/g, "").trim();
  if (!t) return { kind: "unknown" };

  if (has(t, "aide", "help", "que peux tu", "quoi dire", "commandes")) return { kind: "help" };
  if (has(t, "deconnect", "logout", "sign out")) return { kind: "logout" };
  if (has(t, "mode clair", "mode jour", "theme clair", "light mode", "lumiere")) return { kind: "theme", value: "light" };
  if (has(t, "mode sombre", "mode nuit", "theme sombre", "dark mode", "futur")) return { kind: "theme", value: "dark" };
  if (has(t, "actualise", "rafraich", "recharge", "refresh", "mets a jour")) return { kind: "refresh" };

  if (has(t, "en direct", "live maintenant", "qui est en live", "en live")) return { kind: "ask", topic: "live" };

  const s = t.match(SEARCH);
  if (s && s[1] && s[1].trim().length >= 2) {
    const q = s[1].trim();
    const page = q.split(" ").length <= 2 ? findPage(q, nav) : null;
    return page ? { kind: "open", href: page.href, label: page.label } : { kind: "search", q };
  }

  if (has(t, "combien", "nombre", "how many", "total")) {
    if (has(t, "direct", "live")) return { kind: "ask", topic: "live" };
    if (has(t, "attente", "valider", "attend")) return { kind: "ask", topic: "queues" };
    return { kind: "ask", topic: "count" };
  }
  if (has(t, "qui s est inscrit", "derniers inscrits", "dernier inscrit", "nouveaux inscrits", "nouvel inscrit", "nouveaux membres", "recemment", "dernierement"))
    return { kind: "ask", topic: "recent" };
  if (has(t, "attend", "a valider", "en attente", "a faire", "urgent", "todo", "file"))
    return { kind: "ask", topic: "queues" };

  // "ouvre / va / montre / affiche ..." or just the page name.
  const page = findPage(t, nav);
  if (page) return { kind: "open", href: page.href, label: page.label };
  return { kind: "unknown" };
}

function findPage(t: string, nav: NavItem[]): NavItem | null {
  let best: NavItem | null = null;
  let bestLen = 0;
  for (const n of nav) {
    for (const w of [fold(n.label), ...n.say]) {
      if (t.includes(w) && w.length > bestLen) {
        best = n;
        bestLen = w.length;
      }
    }
  }
  return best;
}

export function intentTag(i: Intent): string {
  switch (i.kind) {
    case "open":
      return `open:${i.href}`;
    case "search":
      return "search:users";
    case "ask":
      return `ask:${i.topic}`;
    case "theme":
      return `theme:${i.value}`;
    default:
      return i.kind;
  }
}

/** Minimal typing for the browser's speech recognition (Chrome, Edge, Safari on iPhone and Mac). */
export interface Recognition {
  lang: string;
  interimResults: boolean;
  continuous: boolean;
  maxAlternatives: number;
  start(): void;
  stop(): void;
  abort(): void;
  onresult: ((e: { resultIndex: number; results: ArrayLike<ArrayLike<{ transcript: string }> & { isFinal: boolean }> }) => void) | null;
  onerror: ((e: { error: string }) => void) | null;
  onend: (() => void) | null;
}

export function createRecognition(): Recognition | null {
  if (typeof window === "undefined") return null;
  const w = window as unknown as { SpeechRecognition?: new () => Recognition; webkitSpeechRecognition?: new () => Recognition };
  const Ctor = w.SpeechRecognition ?? w.webkitSpeechRecognition;
  if (!Ctor) return null;
  const r = new Ctor();
  r.lang = "fr-FR";
  r.interimResults = true;
  r.continuous = false;
  r.maxAlternatives = 1;
  return r;
}

export function speak(text: string) {
  if (typeof window === "undefined" || !("speechSynthesis" in window)) return;
  try {
    window.speechSynthesis.cancel();
    const u = new SpeechSynthesisUtterance(text);
    u.lang = "fr-FR";
    const fr = window.speechSynthesis.getVoices().find((v) => v.lang.startsWith("fr"));
    if (fr) u.voice = fr;
    u.rate = 1.03;
    window.speechSynthesis.speak(u);
  } catch {
    /* speech is a bonus: the answer is also written on screen */
  }
}
