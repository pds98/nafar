import type { Metadata, Viewport } from "next";
import type { ReactNode } from "react";
import "./globals.css";
import "./cockpit.css";
import { AuthProvider } from "@/lib/auth";
import { AppShell } from "@/components/AppShell";

export const metadata: Metadata = {
  title: "NAFAR — Console d'administration",
  description: "Console d'organisation des événements NAFAR",
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  themeColor: "#050f15",
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="fr" dir="ltr" data-theme="cockpit">
      <head>
        {/* Design-system fonts: Cormorant (display), Manrope (UI), Amiri (Arabic / Quranic text).
            Self-host them for production (privacy, offline kiosks); system fallbacks apply meanwhile. */}
        <link rel="preconnect" href="https://fonts.googleapis.com" />
        <link rel="preconnect" href="https://fonts.gstatic.com" crossOrigin="anonymous" />
        <link
          rel="stylesheet"
          href="https://fonts.googleapis.com/css2?family=Amiri:wght@400;700&family=Cormorant:wght@600&family=Manrope:wght@400;600;700;800&family=Space+Grotesk:wght@500;600;700&display=swap"
        />
      </head>
      <body>
        <AuthProvider>
          <AppShell>{children}</AppShell>
        </AuthProvider>
      </body>
    </html>
  );
}
