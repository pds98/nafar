"use client";

import Link from "next/link";
import { usePathname, useRouter } from "next/navigation";
import { useEffect, type ReactNode } from "react";
import { useAuth } from "@/lib/auth";
import { formatDateTime } from "@/lib/format";
import { formatPhone } from "@/lib/phone";
import { SimBadge } from "./SimBadge";

const NAV: { href: string; label: string; roles?: string[] }[] = [
  { href: "/users", label: "Inscrits", roles: ["platform_admin"] },
  { href: "/events", label: "Événements" },
  { href: "/venues", label: "Lieux (validation)" },
  { href: "/assisted", label: "Inscription assistée" },
  { href: "/operations", label: "Opérations" },
  { href: "/talents", label: "Talents (comité)", roles: ["committee"] },
  { href: "/jury", label: "Espace juré", roles: ["juror"] },
  { href: "/academy", label: "Academy (comité)", roles: ["committee", "platform_admin"] },
  { href: "/teaching", label: "Enseigner (Academy)" },
  { href: "/community", label: "Communauté (modération)", roles: ["committee", "platform_admin", "regional_coord"] },
  { href: "/impact", label: "Impact (daaras)", roles: ["committee", "platform_admin"] },
  { href: "/videos", label: "Vidéos (vérification)", roles: ["committee", "platform_admin", "media_team"] },
  { href: "/tours", label: "Tournées (carte)", roles: ["committee", "platform_admin", "media_team"] },
];

/** Authenticated layout: sidebar + auth guard. The login page renders without it. */
export function AppShell({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  const { me, loading, logout } = useAuth();
  const isLogin = pathname === "/login";

  useEffect(() => {
    if (!loading && !me && !isLogin) router.replace("/login");
  }, [loading, me, isLogin, router]);

  if (isLogin) return <>{children}</>;
  if (loading || !me) {
    return (
      <div className="login-wrap">
        <p className="muted">Chargement…</p>
      </div>
    );
  }

  return (
    <div className="shell">
      <nav className="sidebar" aria-label="Navigation principale">
        <div className="brand">NAFAR</div>
        {NAV.filter(
          (n) => !n.roles || me.roles.some((r) => n.roles?.includes(r.role)),
        ).map((n) => (
          <Link
            key={n.href}
            href={n.href}
            className={pathname.startsWith(n.href) ? "active" : ""}
          >
            {n.label}
          </Link>
        ))}
        <div className="spacer" />
        <div className="small" style={{ color: "var(--nf-sage)" }}>
          <div style={{ marginBottom: 4 }}>Intégrations</div>
          <div className="stack" style={{ gap: 4 }}>
            <span>
              SMS <SimBadge />
            </span>
            <span>
              Diffusion en direct <SimBadge />
            </span>
            <span>
              Paiements <SimBadge />
            </span>
          </div>
        </div>
        <div className="who">
          {me.full_name}
          {me.phone && (
            <>
              <br />
              <span className="small" dir="ltr">
                {formatPhone(me.phone)}
              </span>{" "}
              <span
                className="small"
                title={
                  me.phone_verified_at
                    ? `Numéro vérifié par SMS le ${formatDateTime(me.phone_verified_at)}`
                    : "Numéro non vérifié par SMS"
                }
              >
                {me.phone_verified_at ? "✓ vérifié" : "non vérifié"}
              </span>
            </>
          )}
          <br />
          <span className="small">
            {me.roles
              .map((r) =>
                r.scope_type === "platform"
                  ? r.role
                  : `${r.role}@${r.scope_type}`,
              )
              .join(", ") || "—"}
          </span>
        </div>
        <button
          className="secondary"
          style={{ color: "var(--nf-sage)", borderColor: "var(--nf-sage)" }}
          onClick={() => {
            logout();
            router.replace("/login");
          }}
        >
          Se déconnecter
        </button>
      </nav>
      <main className="main">{children}</main>
    </div>
  );
}
