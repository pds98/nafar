"use client";

/**
 * The console's brain: voice control, the command bar (Ctrl/⌘ K) and the light/dark theme.
 * Speech is recognised by the browser itself (free, nothing to install). Only the words of each
 * command are sent, to the audit log; the sound never leaves the device.
 */

import { useRouter } from "next/navigation";
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { api } from "@/lib/api";
import { useAuth } from "@/lib/auth";
import { fold, visibleNav, type NavItem } from "@/lib/nav";
import { createRecognition, EXAMPLES, intentTag, parseCommand, speak, type Intent, type Recognition } from "@/lib/voice";
import { Icon } from "./Icon";

type Theme = "dark" | "light";
type Phase = "idle" | "listening" | "thinking" | "answer";

interface ConsoleState {
  theme: Theme;
  setTheme: (t: Theme) => void;
  voiceSupported: boolean;
  phase: Phase;
  listen: () => void;
  openPalette: () => void;
  nav: NavItem[];
}

const Ctx = createContext<ConsoleState | null>(null);

export function useConsole(): ConsoleState {
  const c = useContext(Ctx);
  if (!c) throw new Error("useConsole must be used inside <ConsoleProvider>");
  return c;
}

const THEME_KEY = "nafar_admin_theme";
export const REFRESH_EVENT = "nafar:refresh";

const QUEUE_LABELS: Record<string, string> = {
  venues: "lieux",
  teachers: "enseignants",
  daaras: "daaras ou besoins",
  videos: "vidéos",
  reports: "signalements",
};

function plural(n: number, one: string, many: string) {
  return `${n} ${n > 1 ? many : one}`;
}

export function ConsoleProvider({ children }: { children: ReactNode }) {
  const router = useRouter();
  const { me, logout } = useAuth();
  const roles = useMemo(() => me?.roles.map((r) => r.role) ?? [], [me]);
  const isAdmin = roles.includes("platform_admin");
  const nav = useMemo(() => visibleNav(roles), [roles]);

  const [theme, setThemeState] = useState<Theme>("dark");
  const [phase, setPhase] = useState<Phase>("idle");
  const [heard, setHeard] = useState("");
  const [answer, setAnswer] = useState("");
  const [overlay, setOverlay] = useState(false);
  const [palette, setPalette] = useState(false);
  const [voiceSupported, setVoiceSupported] = useState(false);
  const rec = useRef<Recognition | null>(null);
  const finalText = useRef("");

  useEffect(() => {
    const saved = window.localStorage.getItem(THEME_KEY);
    if (saved === "light" || saved === "dark") setThemeState(saved);
    setVoiceSupported(createRecognition() !== null);
  }, []);

  useEffect(() => {
    document.documentElement.dataset.theme = theme === "dark" ? "cockpit" : "light";
  }, [theme]);

  const setTheme = useCallback((t: Theme) => {
    setThemeState(t);
    window.localStorage.setItem(THEME_KEY, t);
  }, []);

  const reply = useCallback((text: string, voice: boolean) => {
    setAnswer(text);
    setPhase("answer");
    if (voice) speak(text);
  }, []);

  const execute = useCallback(
    async (text: string, source: "voice" | "typed") => {
      const intent: Intent = parseCommand(text, nav);
      const voice = source === "voice";
      setHeard(text);
      setPhase("thinking");
      if (isAdmin) api.voiceLog(`${voice ? "" : "⌨ "}${text}`, intentTag(intent)).catch(() => undefined);
      switch (intent.kind) {
        case "open":
          router.push(intent.href);
          reply(`J'ouvre ${intent.label}.`, voice);
          break;
        case "search":
          if (!isAdmin) {
            reply("La recherche des inscrits est réservée aux administrateurs.", voice);
            break;
          }
          router.push(`/users?q=${encodeURIComponent(intent.q)}`);
          reply(`Je cherche « ${intent.q} » parmi les inscrits.`, voice);
          break;
        case "ask": {
          if (!isAdmin) {
            reply("Ces chiffres sont réservés aux administrateurs.", voice);
            break;
          }
          try {
            const o = await api.overview();
            if (intent.topic === "count") {
              reply(
                `${plural(o.users_total, "personne inscrite", "personnes inscrites")} au total, dont ${o.users_24h} ces dernières 24 heures et ${o.users_7d} cette semaine.`,
                voice,
              );
            } else if (intent.topic === "recent") {
              const names = o.recent_signups.slice(0, 3).map((u) => u.full_name);
              reply(names.length ? `Les derniers inscrits : ${names.join(", ")}.` : "Personne ne s'est encore inscrit.", voice);
            } else if (intent.topic === "queues") {
              const waiting = Object.entries(o.queues).filter(([, n]) => n > 0);
              reply(
                waiting.length
                  ? `En attente : ${waiting.map(([k, n]) => `${n} ${QUEUE_LABELS[k] ?? k}`).join(", ")}.`
                  : "Rien n'attend de validation. Tout est à jour.",
                voice,
              );
            } else {
              reply(o.live_now ? `${plural(o.live_now, "direct", "directs")} en ce moment.` : "Aucun direct en ce moment.", voice);
            }
          } catch {
            reply("Je n'arrive pas à joindre le serveur.", voice);
          }
          break;
        }
        case "theme":
          setTheme(intent.value);
          reply(intent.value === "dark" ? "Mode cockpit activé." : "Mode clair activé.", voice);
          break;
        case "refresh":
          window.dispatchEvent(new Event(REFRESH_EVENT));
          router.refresh();
          reply("C'est à jour.", voice);
          break;
        case "logout":
          reply("À bientôt.", voice);
          logout();
          router.replace("/login");
          break;
        case "help":
          reply(`Essayez : ${EXAMPLES.slice(0, 4).join(" ; ")}.`, voice);
          break;
        default:
          reply("Je n'ai pas compris. Dites par exemple : « ouvre les inscrits » ou « combien d'inscrits ».", voice);
      }
    },
    [nav, isAdmin, router, reply, setTheme, logout],
  );

  const listen = useCallback(() => {
    setOverlay(true);
    setAnswer("");
    setHeard("");
    const r = createRecognition();
    if (!r) {
      setPhase("answer");
      setAnswer("La voix n'est pas disponible dans ce navigateur. Tapez la commande ci-dessous.");
      return;
    }
    rec.current?.abort();
    rec.current = r;
    finalText.current = "";
    r.onresult = (e) => {
      let interim = "";
      for (let i = e.resultIndex; i < e.results.length; i++) {
        const res = e.results[i];
        if (res.isFinal) finalText.current += res[0].transcript;
        else interim += res[0].transcript;
      }
      setHeard((finalText.current + interim).trim());
    };
    r.onerror = (e) => {
      if (e.error === "not-allowed" || e.error === "service-not-allowed") {
        setPhase("answer");
        setAnswer("Le micro est refusé. Autorisez-le dans les réglages du navigateur, ou tapez la commande.");
      } else if (e.error === "no-speech") {
        setPhase("answer");
        setAnswer("Je n'ai rien entendu. Touchez l'orbe et parlez.");
      }
    };
    r.onend = () => {
      const said = finalText.current.trim();
      if (said) void execute(said, "voice");
      else setPhase((p) => (p === "listening" ? "idle" : p));
    };
    setPhase("listening");
    try {
      r.start();
    } catch {
      setPhase("idle");
    }
  }, [execute]);

  const closeOverlay = useCallback(() => {
    rec.current?.abort();
    setOverlay(false);
    setPhase("idle");
  }, []);

  const openPalette = useCallback(() => setPalette(true), []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        setPalette((p) => !p);
      } else if (e.key === "Escape") {
        setPalette(false);
        closeOverlay();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [closeOverlay]);

  const value = useMemo(
    () => ({ theme, setTheme, voiceSupported, phase, listen, openPalette, nav }),
    [theme, setTheme, voiceSupported, phase, listen, openPalette, nav],
  );

  return (
    <Ctx.Provider value={value}>
      {children}
      {overlay && (
        <div className="voice-overlay" role="dialog" aria-modal="true" aria-label="Commande vocale" onClick={closeOverlay}>
          <div className="voice-panel" onClick={(e) => e.stopPropagation()}>
            <button className="icon-btn voice-close" aria-label="Fermer" onClick={closeOverlay}>
              <Icon name="close" />
            </button>
            <button
              className={`orb big ${phase}`}
              aria-label={phase === "listening" ? "J'écoute" : "Parler"}
              onClick={() => (phase === "listening" ? rec.current?.stop() : listen())}
            >
              <span className="orb-core">
                <Icon name="mic" size={34} />
              </span>
              <span className="orb-ring r1" />
              <span className="orb-ring r2" />
              <span className="orb-ring r3" />
            </button>
            <p className="voice-state">
              {phase === "listening" ? "J'écoute…" : phase === "thinking" ? "Je m'en occupe…" : phase === "answer" ? "" : "Touchez l'orbe et parlez"}
            </p>
            {heard && <p className="voice-heard">« {heard} »</p>}
            {answer && (
              <p className="voice-answer" aria-live="polite">
                {answer}
              </p>
            )}
            <div className="voice-examples">
              {EXAMPLES.slice(0, 6).map((ex) => (
                <button key={ex} className="chip" onClick={() => void execute(ex, "typed")}>
                  {ex}
                </button>
              ))}
            </div>
            <TypedCommand
              onRun={(t) => void execute(t, "typed")}
              placeholder="…ou tapez une commande"
              autoFocus={!voiceSupported}
            />
          </div>
        </div>
      )}
      {palette && <Palette nav={nav} onClose={() => setPalette(false)} onRun={(t) => void execute(t, "typed")} onVoice={() => {
        setPalette(false);
        listen();
      }} />}
    </Ctx.Provider>
  );
}

function TypedCommand({ onRun, placeholder, autoFocus }: { onRun: (t: string) => void; placeholder: string; autoFocus?: boolean }) {
  const [v, setV] = useState("");
  return (
    <form
      className="typed-command"
      onSubmit={(e) => {
        e.preventDefault();
        if (v.trim()) onRun(v.trim());
        setV("");
      }}
    >
      <input value={v} onChange={(e) => setV(e.target.value)} placeholder={placeholder} aria-label="Commande" autoFocus={autoFocus} />
      <button type="submit" className="icon-btn" aria-label="Lancer">
        <Icon name="arrow" />
      </button>
    </form>
  );
}

function Palette({ nav, onClose, onRun, onVoice }: { nav: NavItem[]; onClose: () => void; onRun: (t: string) => void; onVoice: () => void }) {
  const router = useRouter();
  const [q, setQ] = useState("");
  const [sel, setSel] = useState(0);
  const f = fold(q);
  const pages = nav.filter((n) => !f || fold(n.label).includes(f) || n.say.some((w) => w.includes(f) || f.includes(w)));
  const items: { key: string; label: string; hint: string; go: () => void }[] = [
    ...pages.map((n) => ({ key: n.href, label: n.label, hint: n.group, go: () => router.push(n.href) })),
    ...(q.trim()
      ? [{ key: "run", label: `« ${q.trim()} »`, hint: "Lancer la commande", go: () => onRun(q.trim()) }]
      : EXAMPLES.slice(0, 4).map((ex) => ({ key: ex, label: ex, hint: "Commande", go: () => onRun(ex) }))),
  ];
  const pick = (i: number) => {
    items[i]?.go();
    onClose();
  };
  return (
    <div className="voice-overlay top" role="dialog" aria-modal="true" aria-label="Barre de commande" onClick={onClose}>
      <div className="palette" onClick={(e) => e.stopPropagation()}>
        <div className="palette-input">
          <Icon name="search" />
          <input
            autoFocus
            value={q}
            placeholder="Aller à… ou demander quelque chose"
            onChange={(e) => {
              setQ(e.target.value);
              setSel(0);
            }}
            onKeyDown={(e) => {
              if (e.key === "ArrowDown") {
                e.preventDefault();
                setSel((s) => Math.min(items.length - 1, s + 1));
              } else if (e.key === "ArrowUp") {
                e.preventDefault();
                setSel((s) => Math.max(0, s - 1));
              } else if (e.key === "Enter") {
                e.preventDefault();
                pick(q.trim() && pages.length === 0 ? items.length - 1 : sel);
              }
            }}
            aria-label="Rechercher une page ou une commande"
          />
          <button className="icon-btn" aria-label="Parler" onClick={onVoice}>
            <Icon name="mic" />
          </button>
        </div>
        <ul className="palette-list">
          {items.map((it, i) => (
            <li key={it.key}>
              <button className={i === sel ? "on" : ""} onMouseEnter={() => setSel(i)} onClick={() => pick(i)}>
                <span>{it.label}</span>
                <span className="hint">{it.hint}</span>
              </button>
            </li>
          ))}
        </ul>
        <p className="palette-foot">Entrée pour ouvrir · Échap pour fermer · Ctrl/⌘ K à tout moment</p>
      </div>
    </div>
  );
}
