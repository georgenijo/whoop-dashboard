// Pure helpers for the workout route map (no MapLibre import, so they are unit
// testable and never end up in a bundle on their own).

/** OpenFreeMap vector style. Free, no API key, no account. The map's hosts are
 *  allow-listed in src/lib/security-headers.ts (connect-src, one host). */
export const OPENFREEMAP_STYLE_URL = "https://tiles.openfreemap.org/styles/positron";

type Rgb = [number, number, number];

type Parsed = { rgb: Rgb; alpha: number };

function parseWithAlpha(input: string): Parsed | null {
  const hex = /^\s*#([0-9a-f]{3}|[0-9a-f]{6})\s*$/i.exec(input);
  if (hex) {
    const h = hex[1].length === 3 ? hex[1].replace(/./g, (c) => c + c) : hex[1];
    const n = parseInt(h, 16);
    return { rgb: [(n >> 16) & 255, (n >> 8) & 255, n & 255], alpha: 1 };
  }
  const m = /^\s*(rgba?|hsla?)\(([^)]+)\)\s*$/i.exec(input);
  if (!m) return null;
  const parts = m[2].split(/[\s,/]+/).filter(Boolean);
  if (parts.length < 3) return null;
  const num = (s: string, pct = 1) => (s.endsWith("%") ? (parseFloat(s) / 100) * pct : parseFloat(s));
  const alpha = parts.length > 3 ? num(parts[3]) : 1;
  if (!Number.isFinite(alpha)) return null;
  if (m[1].toLowerCase().startsWith("rgb")) {
    const rgb = parts.slice(0, 3).map((p) => num(p, 255));
    return rgb.every(Number.isFinite) ? { rgb: rgb as Rgb, alpha } : null;
  }
  const h = (((parseFloat(parts[0]) % 360) + 360) % 360) / 360;
  const s = num(parts[1]);
  const l = num(parts[2]);
  if (![h, s, l].every(Number.isFinite)) return null;
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  const hue = (t: number) => {
    const x = (t + 1) % 1;
    if (x < 1 / 6) return p + (q - p) * 6 * x;
    if (x < 1 / 2) return q;
    if (x < 2 / 3) return p + (q - p) * (2 / 3 - x) * 6;
    return p;
  };
  return { rgb: [hue(h + 1 / 3) * 255, hue(h) * 255, hue(h - 1 / 3) * 255], alpha };
}

/** `#rgb`, `#rrggbb`, `rgb()/rgba()/hsl()/hsla()` string -> [r, g, b] (0..255), or null. */
export function parseCssColor(input: string): Rgb | null {
  return parseWithAlpha(input)?.rgb ?? null;
}

function luma([r, g, b]: Rgb): number {
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

type Role = "area" | "line" | "text" | "halo";

/** Re-tone one light-theme colour for the dark app theme. Land and water become
 *  near-black, roads/borders stay a step lighter than land, labels turn light. */
function darkenColor(css: string, role: Role): string {
  const parsed = parseWithAlpha(css);
  if (!parsed) return css;
  const g = luma(parsed.rgb);
  let out: number;
  if (role === "area") out = clamp(8 + ((g - 150) / 105) * 26, 8, 40);
  else if (role === "line") out = clamp(22 + ((g - 150) / 105) * 52, 22, 78);
  else if (role === "text") out = clamp(255 - g, 120, 215);
  else out = clamp(255 - g, 0, 36);
  const c = (k: number) => Math.round(clamp(out * k, 0, 255));
  // A faint cool tint matches the app's blue-black surfaces.
  const rgb = `${c(0.96)}, ${c(0.98)}, ${c(1.06)}`;
  // Keep translucency (positron fades minor roads and boundaries with alpha).
  return parsed.alpha < 1 ? `rgba(${rgb}, ${Math.round(parsed.alpha * 100) / 100})` : `rgb(${rgb})`;
}

function mapColors(value: unknown, role: Role): unknown {
  if (typeof value === "string") return darkenColor(value, role);
  if (Array.isArray(value)) return value.map((v) => mapColors(v, role));
  return value;
}

type StyleLayer = { id?: string; type?: string; paint?: Record<string, unknown>; [k: string]: unknown };
type StyleLike = { layers?: StyleLayer[]; [k: string]: unknown };

/**
 * Turn OpenFreeMap's light "positron" style into a dark one by re-toning its
 * colours (the service ships no dark style). Never mutates its input; leaves
 * anything it does not understand untouched, so the worst case is a light map.
 */
export function darkenStyle<T extends StyleLike>(style: T): T {
  const layers = (style.layers ?? []).map((layer) => {
    if (!layer.paint) return layer;
    const paint: Record<string, unknown> = { ...layer.paint };
    for (const key of Object.keys(paint)) {
      if (!key.endsWith("-color")) continue;
      const role: Role =
        key === "text-halo-color" || key === "icon-halo-color"
          ? "halo"
          : key === "text-color" || key === "icon-color"
            ? "text"
            : key === "line-color"
              ? "line"
              : "area";
      paint[key] = mapColors(paint[key], role);
    }
    return { ...layer, paint };
  });
  return { ...style, layers };
}

// ---- Fallback: the bare route shape as SVG --------------------------------------

export type RouteSvg = {
  width: number;
  height: number;
  /** SVG path `d` for the route. */
  d: string;
  start: [number, number];
  finish: [number, number];
};

/**
 * Project [lat, lon] points to an SVG viewBox of at most `maxSize` x `maxSize`
 * (aspect-correct equirectangular, north up) with `pad` units of margin. Used
 * when tiles or WebGL are unavailable: the route still shows, just without a map.
 */
export function routeToSvg(
  points: [number, number][],
  bbox: [number, number, number, number],
  maxSize = 400,
  pad = 14,
): RouteSvg | null {
  if (points.length < 2) return null;
  const [minLat, minLon, maxLat, maxLon] = bbox;
  const cosLat = Math.cos((((minLat + maxLat) / 2) * Math.PI) / 180);
  const spanX = Math.max((maxLon - minLon) * cosLat, 1e-9);
  const spanY = Math.max(maxLat - minLat, 1e-9);
  const inner = maxSize - pad * 2;
  const scale = inner / Math.max(spanX, spanY);
  const width = Math.round(spanX * scale + pad * 2);
  const height = Math.round(spanY * scale + pad * 2);
  const project = ([lat, lon]: [number, number]): [number, number] => [
    Math.round((pad + (lon - minLon) * cosLat * scale) * 10) / 10,
    Math.round((pad + (maxLat - lat) * scale) * 10) / 10,
  ];
  const projected = points.map(project);
  const d = projected.map(([x, y], i) => `${i === 0 ? "M" : "L"}${x},${y}`).join("");
  return { width, height, d, start: projected[0], finish: projected[projected.length - 1] };
}
