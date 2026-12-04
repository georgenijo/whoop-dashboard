import { inflateRawSync } from "node:zlib";

// Minimal ZIP reader for Garmin's original-file download: a zip holding one
// `<id>_ACTIVITY.fit`. Node has no built-in unzip and a new dependency is not
// worth ~60 lines. It reads the central directory (so entries written with a
// trailing data descriptor work), supports stored and deflate entries, rejects
// ZIP64, and bounds the inflated size so a hostile archive cannot balloon.

export const MAX_ZIP_BYTES = 30 * 1024 * 1024;
export const MAX_FIT_BYTES = 120 * 1024 * 1024;

const EOCD_SIG = 0x06054b50;
const CD_SIG = 0x02014b50;
const LOCAL_SIG = 0x04034b50;

export class ArchiveError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ArchiveError";
  }
}

export function looksLikeZip(buf: Uint8Array): boolean {
  return buf.length >= 4 && buf[0] === 0x50 && buf[1] === 0x4b && buf[2] === 0x03 && buf[3] === 0x04;
}

/** True when bytes 8..11 are ".FIT" (the FIT file header marker). */
export function looksLikeFit(buf: Uint8Array): boolean {
  return (
    buf.length >= 12 &&
    buf[8] === 0x2e &&
    buf[9] === 0x46 &&
    buf[10] === 0x49 &&
    buf[11] === 0x54
  );
}

/** The first `.fit` entry of a zip archive, inflated. */
export function extractFirstFitFromZip(zip: Buffer): Buffer {
  if (zip.length > MAX_ZIP_BYTES) throw new ArchiveError("zip too large");
  // End-of-central-directory record: last 22..65557 bytes.
  let eocd = -1;
  const lowest = Math.max(0, zip.length - 22 - 0xffff);
  for (let i = zip.length - 22; i >= lowest; i -= 1) {
    if (zip.readUInt32LE(i) === EOCD_SIG) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new ArchiveError("zip end record not found");
  const entryCount = zip.readUInt16LE(eocd + 10);
  const cdOffset = zip.readUInt32LE(eocd + 16);
  if (entryCount === 0xffff || cdOffset === 0xffffffff) {
    throw new ArchiveError("zip64 is not supported");
  }

  let p = cdOffset;
  for (let n = 0; n < entryCount; n += 1) {
    if (p + 46 > zip.length || zip.readUInt32LE(p) !== CD_SIG) {
      throw new ArchiveError("zip central directory is corrupt");
    }
    const method = zip.readUInt16LE(p + 10);
    const compressedSize = zip.readUInt32LE(p + 20);
    const uncompressedSize = zip.readUInt32LE(p + 24);
    const nameLen = zip.readUInt16LE(p + 28);
    const extraLen = zip.readUInt16LE(p + 30);
    const commentLen = zip.readUInt16LE(p + 32);
    const localOffset = zip.readUInt32LE(p + 42);
    const name = zip.toString("utf8", p + 46, p + 46 + nameLen);
    p += 46 + nameLen + extraLen + commentLen;

    if (!name.toLowerCase().endsWith(".fit")) continue;
    if (compressedSize === 0xffffffff || uncompressedSize === 0xffffffff) {
      throw new ArchiveError("zip64 entry is not supported");
    }
    if (uncompressedSize > MAX_FIT_BYTES) throw new ArchiveError("fit entry too large");
    if (localOffset + 30 > zip.length || zip.readUInt32LE(localOffset) !== LOCAL_SIG) {
      throw new ArchiveError("zip local header is corrupt");
    }
    const dataStart =
      localOffset + 30 + zip.readUInt16LE(localOffset + 26) + zip.readUInt16LE(localOffset + 28);
    const dataEnd = dataStart + compressedSize;
    if (dataEnd > zip.length) throw new ArchiveError("zip entry is truncated");
    const data = zip.subarray(dataStart, dataEnd);
    if (method === 0) return Buffer.from(data);
    if (method === 8) {
      try {
        return inflateRawSync(data, { maxOutputLength: MAX_FIT_BYTES });
      } catch {
        throw new ArchiveError("zip entry could not be inflated");
      }
    }
    throw new ArchiveError(`unsupported zip compression method ${method}`);
  }
  throw new ArchiveError("no .fit entry in zip");
}

/** Accepts either a zip (what Garmin sends) or a bare FIT file. */
export function unpackActivityFile(bytes: Buffer): { format: "zip" | "fit"; fit: Buffer } {
  if (looksLikeZip(bytes)) return { format: "zip", fit: extractFirstFitFromZip(bytes) };
  if (looksLikeFit(bytes)) return { format: "fit", fit: bytes };
  throw new ArchiveError("download is neither a zip nor a FIT file");
}
