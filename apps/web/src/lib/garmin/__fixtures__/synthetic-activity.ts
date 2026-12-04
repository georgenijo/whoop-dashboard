import { deflateRawSync } from "node:zlib";
import { Encoder, Profile } from "@garmin/fitsdk";

// Synthetic Garmin activity files for tests. Everything here is generated: the
// route is a made-up loop (a ~300 m circle) near a made-up point, never a real
// recording, and the files are built with Garmin's own encoder so the decoder
// is exercised on genuine FIT bytes.

/** Fictional centre of the synthetic loop. */
export const SYNTH_CENTER = { lat: 12.5, lon: 34.5 };
const SEMI_PER_DEG = 2 ** 31 / 180;

export type SyntheticFitOptions = {
  startMs?: number;
  seconds?: number;
  sport?: "running" | "cycling";
  /** Laps to emit; the run is split evenly across them. */
  laps?: number;
  /** Emit position fields on records. */
  gps?: boolean;
  /** Emit HR on records. */
  hr?: boolean;
  /** Emit per-record step length (mm). */
  stepLengthMm?: number;
  /** Session feel (0-100) and RPE (x10, 10-100), as the watch stores them. */
  workoutFeel?: number;
  workoutRpe?: number;
};

export function buildSyntheticFit(opts: SyntheticFitOptions = {}): Uint8Array {
  const startMs = opts.startMs ?? Date.UTC(2026, 10, 30, 22, 51, 40);
  const seconds = opts.seconds ?? 1200;
  const sport = opts.sport ?? "running";
  const lapCount = opts.laps ?? 4;
  const gps = opts.gps ?? true;
  const withHr = opts.hr ?? true;
  const radiusDeg = 0.0027; // ~300 m
  const at = (s: number) => new Date(startMs + s * 1000);

  const enc = new Encoder();
  // The SDK types messages by a generic `Mesg`; the profile fields are looser at runtime.
  const put = (mesgNum: number, mesg: Record<string, unknown>) => enc.onMesg(mesgNum, mesg as never);
  put(Profile.MesgNum.FILE_ID, {
    type: "activity",
    manufacturer: "garmin",
    product: 1,
    timeCreated: at(0),
  });
  for (let s = 0; s < seconds; s++) {
    const angle = (s / seconds) * 2 * Math.PI;
    const rec: Record<string, unknown> = {
      timestamp: at(s),
      enhancedSpeed: 3 + 0.5 * Math.sin(angle),
      enhancedAltitude: 100 + 20 * Math.sin(angle),
      distance: s * 3,
      cadence: 82,
      fractionalCadence: 0.5,
      power: 230,
    };
    if (opts.stepLengthMm != null) rec.stepLength = opts.stepLengthMm;
    if (withHr) rec.heartRate = 120 + Math.round(40 * (s / seconds));
    if (gps) {
      rec.positionLat = Math.round((SYNTH_CENTER.lat + radiusDeg * Math.sin(angle)) * SEMI_PER_DEG);
      rec.positionLong = Math.round((SYNTH_CENTER.lon + radiusDeg * Math.cos(angle)) * SEMI_PER_DEG);
    }
    put(Profile.MesgNum.RECORD, rec);
  }
  const lapSec = Math.floor(seconds / lapCount);
  for (let i = 0; i < lapCount; i++) {
    put(Profile.MesgNum.LAP, {
      timestamp: at((i + 1) * lapSec),
      startTime: at(i * lapSec),
      totalElapsedTime: lapSec,
      totalTimerTime: lapSec,
      totalDistance: lapSec * 3,
      avgHeartRate: 130 + i * 5,
      maxHeartRate: 135 + i * 5,
      enhancedAvgSpeed: 3,
      totalAscent: 10 + i,
      totalDescent: 8 + i,
      avgCadence: 82,
      avgFractionalCadence: 0.5,
      avgPower: 230,
    });
  }
  put(Profile.MesgNum.SESSION, {
    timestamp: at(seconds),
    startTime: at(0),
    totalElapsedTime: seconds,
    totalTimerTime: seconds,
    sport,
    subSport: "generic",
    ...(opts.workoutFeel != null ? { workoutFeel: opts.workoutFeel } : {}),
    ...(opts.workoutRpe != null ? { workoutRpe: opts.workoutRpe } : {}),
  });
  return enc.close();
}

// ---- tiny zip writer (one entry), the shape Garmin's download returns ---------

function crc32(buf: Uint8Array): number {
  let c: number;
  let crc = 0xffffffff;
  for (let n = 0; n < buf.length; n++) {
    c = (crc ^ buf[n]) & 0xff;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    crc = (crc >>> 8) ^ c;
  }
  return (crc ^ 0xffffffff) >>> 0;
}

export function buildZip(
  name: string,
  data: Uint8Array,
  method: "deflate" | "store" = "deflate",
): Buffer {
  const raw = Buffer.from(data);
  const body = method === "deflate" ? deflateRawSync(raw) : raw;
  const nameBuf = Buffer.from(name);
  const crc = crc32(raw);
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0);
  local.writeUInt16LE(20, 4);
  local.writeUInt16LE(method === "deflate" ? 8 : 0, 8);
  local.writeUInt32LE(crc, 14);
  local.writeUInt32LE(body.length, 18);
  local.writeUInt32LE(raw.length, 22);
  local.writeUInt16LE(nameBuf.length, 26);
  const central = Buffer.alloc(46);
  central.writeUInt32LE(0x02014b50, 0);
  central.writeUInt16LE(20, 4);
  central.writeUInt16LE(20, 6);
  central.writeUInt16LE(method === "deflate" ? 8 : 0, 10);
  central.writeUInt32LE(crc, 16);
  central.writeUInt32LE(body.length, 20);
  central.writeUInt32LE(raw.length, 24);
  central.writeUInt16LE(nameBuf.length, 28);
  central.writeUInt32LE(0, 42);
  const localPart = Buffer.concat([local, nameBuf, body]);
  const cdPart = Buffer.concat([central, nameBuf]);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(1, 8);
  eocd.writeUInt16LE(1, 10);
  eocd.writeUInt32LE(cdPart.length, 12);
  eocd.writeUInt32LE(localPart.length, 16);
  return Buffer.concat([localPart, cdPart, eocd]);
}
