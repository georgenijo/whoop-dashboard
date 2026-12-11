import type { Metadata, Viewport } from "next";
import "../globals.css";
import "../../styles/quiet-instrument.css";

export const metadata: Metadata = {
  title: "Welcome · Coach",
  description: "Set up your dashboard, coach, and Whoop connection.",
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  viewportFit: "cover",
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#ffffff" },
    { media: "(prefers-color-scheme: dark)", color: "#1a1918" },
  ],
};

// Separate root layout for the (onboarding) route group — mirrors (auth)/.
// Crossing into or out of this group triggers a full page reload (Next.js
// multi-root-layout behaviour), so wizard navigation that leaves /welcome
// uses `window.location.href` instead of `router.push`.
export default function OnboardingLayout({
  children,
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html
      lang="en"
      data-design-system="quiet-instrument"
      data-density="comfortable"
      style={{ colorScheme: "light dark" }}
    >
      <body>{children}</body>
    </html>
  );
}
