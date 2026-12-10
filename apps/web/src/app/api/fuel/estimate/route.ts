import { requireAuth } from "@/lib/auth";
import { ChatImageError, normalizeImageFiles } from "@/lib/coach/images";
import { type EstimateItem, saveFuelEstimate } from "@/lib/db/fuel";
import { FUEL_REASON_STATUS, FuelInferenceError, estimateFood } from "@/lib/fuel/estimate";
import {
  fuelClock,
  localTimeLabel,
  mealForTime,
  noStore,
  parseFuelDate,
  parseInstant,
  parseLoggedItems,
  parseMeal,
} from "@/lib/fuel/request";
import { forModule } from "@/lib/logger";

export const dynamic = "force-dynamic";

const log = forModule("fuel.estimate.route");
const MAX_BODY_BYTES = 30 * 1024 * 1024;
const MAX_NOTE_CHARS = 600;

function field(form: FormData, name: string): string | null {
  const value = form.get(name);
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function sse(event: string, data: unknown): Uint8Array {
  return new TextEncoder().encode(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`);
}

/**
 * POST /api/fuel/estimate (multipart): read a meal from a photo and/or a note
 * on the person's own Coach model. Fields: photo (0-3 JPEG/PNG/WebP files),
 * note, meal, date, eaten_at, and for a correction: correction + previous
 * (JSON { place, items }). At least a photo or a note.
 *
 * Streams text/event-stream: `reading` { line } while it works, then one
 * `estimate` { estimate_id, place, meal, date, eaten_at, items } or one
 * `error` { reason, message }. Nothing is logged; the photo is not stored.
 */
export async function POST(req: Request) {
  try {
    const { user } = await requireAuth(req);
    if (!req.headers.get("content-type")?.toLowerCase().startsWith("multipart/form-data")) {
      return noStore({ error: "multipart/form-data required" }, { status: 415 });
    }
    const length = Number(req.headers.get("content-length"));
    if (Number.isFinite(length) && length > MAX_BODY_BYTES) {
      return noStore({ error: "request_too_large" }, { status: 413 });
    }
    let form: FormData;
    try {
      form = await req.formData();
    } catch {
      return noStore({ error: "invalid multipart body" }, { status: 400 });
    }

    const files = form.getAll("photo");
    if (files.some((f) => typeof f === "string")) return noStore({ error: "photo must be a file" }, { status: 400 });
    let photos;
    try {
      photos = await normalizeImageFiles(files as File[]);
    } catch (err) {
      if (err instanceof ChatImageError) return noStore({ error: err.code, message: err.message }, { status: err.status });
      throw err;
    }
    const note = field(form, "note")?.slice(0, MAX_NOTE_CHARS) ?? null;
    if (photos.length === 0 && !note) {
      return noStore({ error: "Add a photo or say what you had." }, { status: 400 });
    }

    const { tz, today } = fuelClock(user);
    const eatenAt = parseInstant(field(form, "eaten_at")) ?? new Date().toISOString();
    const rawDate = field(form, "date");
    const date = rawDate == null ? today : parseFuelDate(rawDate, today);
    if (!date) return noStore({ error: "invalid_date" }, { status: 400 });
    const meal = parseMeal(field(form, "meal")) ?? mealForTime(new Date(eatenAt), tz);

    const correction = field(form, "correction")?.slice(0, MAX_NOTE_CHARS) ?? null;
    let previous: { place: string | null; items: EstimateItem[] } | null = null;
    if (correction) {
      try {
        const raw = JSON.parse(field(form, "previous") ?? "null") as { place?: unknown; items?: unknown } | null;
        const items = parseLoggedItems(raw?.items);
        if (typeof items === "string") throw new Error(items);
        previous = { place: typeof raw?.place === "string" ? raw.place.slice(0, 80) : null, items };
      } catch {
        return noStore({ error: "a correction needs the previous estimate" }, { status: 400 });
      }
    }

    const stream = new ReadableStream<Uint8Array>({
      async start(controller) {
        const send = (event: string, data: unknown) => {
          try {
            controller.enqueue(sse(event, data));
          } catch {
            // The client went away; the estimate still finishes and is dropped.
          }
        };
        try {
          const result = await estimateFood(
            user.id,
            {
              photos: photos.map((p) => ({ bytes: p.bytes, mimeType: p.mimeType })),
              note,
              meal,
              localTime: localTimeLabel(new Date(eatenAt), tz),
              correction,
              previous,
            },
            (line) => send("reading", { line }),
            req.signal,
          );
          const saved = saveFuelEstimate(user.id, {
            origin: "sheet",
            date,
            meal,
            eaten_at: eatenAt,
            place: result.place,
            note,
            items: result.items,
          });
          if (!saved) throw new FuelInferenceError("unavailable");
          send("estimate", {
            estimate_id: saved.id,
            place: saved.place,
            meal,
            date,
            eaten_at: eatenAt,
            items: saved.items,
          });
        } catch (err) {
          if (req.signal.aborted) return;
          const failure = err instanceof FuelInferenceError ? err : new FuelInferenceError("unavailable");
          if (!(err instanceof FuelInferenceError)) {
            log.error({ err: err instanceof Error ? err.message : String(err) }, "estimate failed");
          }
          send("error", {
            reason: failure.reason,
            provider: failure.provider,
            status: FUEL_REASON_STATUS[failure.reason],
            message: failure.message,
          });
        } finally {
          try {
            controller.close();
          } catch {
            // already closed
          }
        }
      },
    });
    return new Response(stream, {
      headers: {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache, no-transform",
        Connection: "keep-alive",
        "X-Accel-Buffering": "no",
      },
    });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
