import type { Metadata, Viewport } from "next";
import "../globals.css";
import "../../styles/quiet-instrument.css";

export const metadata: Metadata = {
  title: "Sign in · Coach",
  description:
    "Sign in to access your dashboard, coach, and connected services.",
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

export default function AuthLayout({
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
