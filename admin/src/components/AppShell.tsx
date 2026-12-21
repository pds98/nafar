"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, useState, type ReactNode } from "react";
import { useAuth } from "@/lib/auth";
import type { NavItem } from "@/lib/nav";
import { formatPhone } from "@/lib/phone";
import { ConsoleProvider, useConsole } from "./Console";
import { Icon } from "./Icon";
import { SimBadge } from "./SimBadge";

/** Roles of the public app only: an account with nothing else has no business in the console. */
const APP_ONLY_ROLES = new Set(["guest", "listener", "reciter", "guardian"]);

const ROLE_LABELS: Record<string, string> = {
  platform_admin: "Administrateur",
  committee: "Comité",
  organizer: "Organisation",
  media_team: "Équipe média",
  regional_coord: "Coordination",
  venue_manager: "Lieu",
  event_staff: "Équipe sur place",
  juror: "Juré",
  teacher: "Enseignant",
  school_rep: "Daara",
  sponsor: "Partenaire",
};

function isActive(pathname: string, href: string) {
  return href === "/" ? pathname === "/" : pathname.startsWith(href);
}

/** Authenticated layout: navigation, command bar, voice. The login page renders without it. */
export function AppShell({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  const { me, loading } = useAuth();
  const isLogin = pathname === "/login";

  useEffect(() => {
    if (!loading && !me && !isLogin) router.replace("/login");
  }, [loading, me, isLogin, router]);

  if (isLogin) return <>{children}</>;
  if (loading || !me) {
    return (
      <div className="boot">
        <div className="boot-orb" />
        <p className="muted">Connexion au cockpit…</p>
      </div>
    );
  }
  if (!me.roles.some((r) => !APP_ONLY_ROLES.has(r.role))) return <NoAccess />;

  return (
    <ConsoleProvider>
      <Frame>{children}</Frame>
    </ConsoleProvider>
  );
}

function NoAccess() {
  const { me, logout } = useAuth();
  const router = useRouter();
  return (
    <div className="boot">
      <div className="card glass" style={{ maxWidth: 460 }}>
        <h1>Accès réservé</h1>
        <p>
          Vous êtes connecté{me?.full_name ? ` en tant que ${me.full_name}` : ""}
          {me?.phone ? ` (${formatPhone(me.phone)})` : me?.email ? ` (${me.email})` : ""}, mais ce compte n&apos;a aucun rôle
          d&apos;équipe : il ne peut rien voir ici.
        </p>
        <p className="muted small">
          Connectez-vous avec le compte administrateur, ou demandez à un administrateur de donner un rôle à ce compte.
        </p>
        <button
          onClick={() => {
            logout();
            router.replace("/login");
          }}
        >
          Changer de compte
        </button>
      </div>
    </div>
  );
}

function Frame({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const { nav, listen, openPalette, phase } = useConsole();
  const [menu, setMenu] = useState(false);

  useEffect(() => setMenu(false), [pathname]);

  const dock = ["/", "/users", "/videos"].map((h) => nav.find((n) => n.href === h)).filter(Boolean) as NavItem[];

  return (
    <div className="shell">
      <div className="aurora" aria-hidden="true" />
      <aside className="rail" aria-label="Navigation principale">
        <Brand />
        <NavList nav={nav} pathname={pathname} />
        <div className="spacer" />
        <RailFooter />
      </aside>

      <div className="stage">
        <header className="topbar">
          <div className="topbar-brand">
            <Brand compact />
          </div>
          <button className="command-trigger" onClick={openPalette} aria-label="Ouvrir la barre de commande">
            <Icon name="search" size={18} />
            <span>Aller à… ou demander</span>
            <kbd>⌘K</kbd>
          </button>
          <button className={`orb small ${phase}`} onClick={listen} aria-label="Commande vocale" title="Commande vocale">
            <span className="orb-core">
              <Icon name="mic" size={18} />
            </span>
            <span className="orb-ring r1" />
          </button>
        </header>
        <main className="main">{children}</main>
      </div>

      <nav className="dock" aria-label="Navigation rapide">
        {dock.slice(0, 2).map((n) => (
          <DockLink key={n.href} n={n} on={isActive(pathname, n.href)} />
        ))}
        <button className={`orb dock-orb ${phase}`} onClick={listen} aria-label="Commande vocale">
          <span className="orb-core">
            <Icon name="mic" size={24} />
          </span>
          <span className="orb-ring r1" />
          <span className="orb-ring r2" />
        </button>
        {dock.slice(2, 3).map((n) => (
          <DockLink key={n.href} n={n} on={isActive(pathname, n.href)} />
        ))}
        <button className="dock-link" onClick={() => setMenu(true)} aria-label="Tout le menu">
          <Icon name="menu" />
          <span>Menu</span>
        </button>
      </nav>

      {menu && (
        <div className="drawer" role="dialog" aria-modal="true" aria-label="Menu">
          <div className="drawer-head">
            <Brand />
            <button className="icon-btn" aria-label="Fermer le menu" onClick={() => setMenu(false)}>
              <Icon name="close" />
            </button>
          </div>
          <NavList nav={nav} pathname={pathname} />
          <RailFooter />
        </div>
      )}
    </div>
  );
}

function DockLink({ n, on }: { n: NavItem; on: boolean }) {
  return (
    <Link href={n.href} className={`dock-link${on ? " on" : ""}`}>
      <Icon name={n.icon} />
      <span>{n.label}</span>
    </Link>
  );
}

function Brand({ compact }: { compact?: boolean }) {
  return (
    <Link href="/" className="brand" aria-label="NAFAR, cockpit">
      <span className="brand-mark" aria-hidden="true" />
      <span className="brand-text">
        NAFAR
        {!compact && <small>Console · Vision 2050</small>}
      </span>
    </Link>
  );
}

function NavList({ nav, pathname }: { nav: NavItem[]; pathname: string }) {
  const groups = Array.from(new Set(nav.map((n) => n.group)));
  return (
    <div className="navlist">
      {groups.map((g) => (
        <div key={g} className="navgroup">
          <div className="navgroup-title">{g}</div>
          {nav
            .filter((n) => n.group === g)
            .map((n) => (
              <Link key={n.href} href={n.href} className={`navlink${isActive(pathname, n.href) ? " on" : ""}`}>
                <Icon name={n.icon} size={18} />
                <span>{n.label}</span>
              </Link>
            ))}
        </div>
      ))}
    </div>
  );
}

function RailFooter() {
  const { me, logout } = useAuth();
  const { theme, setTheme } = useConsole();
  const router = useRouter();
  if (!me) return null;
  const roleNames = me.roles
    .filter((r) => !APP_ONLY_ROLES.has(r.role))
    .map((r) => ROLE_LABELS[r.role] ?? r.role)
    .filter((v, i, a) => a.indexOf(v) === i);
  return (
    <div className="rail-foot">
      <div className="sim-line small">
        SMS <SimBadge /> Paiements <SimBadge />
      </div>
      <div className="whoami">
        <span className="avatar" aria-hidden="true">
          {me.full_name.trim().charAt(0).toUpperCase() || "?"}
        </span>
        <span className="who-text">
          <strong>{me.full_name}</strong>
          <span className="small muted">{roleNames.join(" · ")}</span>
        </span>
      </div>
      <div className="row" style={{ gap: 8 }}>
        <button
          className="icon-btn"
          aria-label={theme === "dark" ? "Passer en mode clair" : "Passer en mode cockpit"}
          title={theme === "dark" ? "Mode clair" : "Mode cockpit"}
          onClick={() => setTheme(theme === "dark" ? "light" : "dark")}
        >
          <Icon name={theme === "dark" ? "sun" : "moon"} size={18} />
        </button>
        <button
          className="ghost grow"
          onClick={() => {
            logout();
            router.replace("/login");
          }}
        >
          <Icon name="logout" size={18} /> Se déconnecter
        </button>
      </div>
    </div>
  );
}
