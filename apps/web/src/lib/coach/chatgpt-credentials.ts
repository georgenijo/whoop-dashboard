import Database from "better-sqlite3";
import { randomUUID } from "node:crypto";
import {
  closeSync, constants, fstatSync, fsyncSync, openSync, readFileSync,
  realpathSync, renameSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { z } from "zod";
import { grantSchema, hostId, registrationSchema } from "./chatgpt-oauth";

const MAX_FILE_BYTES = 128 * 1024;

export const exportedRegistrationSchema = z.object({ registration: registrationSchema, hostId });
const authorizationSchema = z.strictObject({
  version: z.literal(1),
  registration: registrationSchema,
  grant: grantSchema.nullable(),
  authorizedAt: z.number().int().positive(),
});
export const localAuthorizationSchema = authorizationSchema.extend({ hostId });
export const serverCredentialsSchema = authorizationSchema.extend({
  ownerAppleSub: z.string().min(1),
  grantRejected: z.literal(true).optional(),
  recoveryAttemptedAt: z.number().int().positive().optional(),
});

export class ProtectedFileError extends Error {
  constructor() {
    super("Could not use the protected ChatGPT file. Use an absolute path in a directory owned by this user with mode 0700, and files with mode 0600.");
    this.name = "ProtectedFileError";
  }
}

function hasCode(error: unknown, code: string): boolean {
  return typeof error === "object" && error !== null && "code" in error && error.code === code;
}

function currentUid(): number {
  const uid = process.getuid?.();
  if (uid === undefined) throw new ProtectedFileError();
  return uid;
}

function protectedPath(path: string): string {
  if (!isAbsolute(path) || !basename(path) || path.endsWith("/") || basename(path) !== basename(resolve(path))) {
    throw new ProtectedFileError();
  }
  const directory = realpathSync(dirname(path));
  const uid = currentUid();
  const directoryStat = statSync(directory);
  if (directoryStat.uid !== uid || (directoryStat.mode & 0o777) !== 0o700) throw new ProtectedFileError();

  // A writable ancestor could let another account swap the directory between operations.
  for (let parent = dirname(directory); ; parent = dirname(parent)) {
    const stat = statSync(parent);
    const systemStickyDirectory = stat.uid === 0 && (stat.mode & 0o1000) !== 0;
    if ((stat.uid !== uid && stat.uid !== 0) || ((stat.mode & 0o022) !== 0 && !systemStickyDirectory)) {
      throw new ProtectedFileError();
    }
    if (parent === dirname(parent)) break;
  }
  return join(directory, basename(path));
}

function openProtectedFile(path: string): number {
  const fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd);
    // A concurrent atomic replacement may unlink this still-readable inode.
    if (!stat.isFile() || stat.uid !== currentUid() || stat.nlink > 1 || (stat.mode & 0o7777) !== 0o600) {
      throw new ProtectedFileError();
    }
    return fd;
  } catch (error) {
    closeSync(fd);
    throw error;
  }
}

function openIfPresent(path: string): number | null {
  try {
    return openProtectedFile(path);
  } catch (error) {
    if (hasCode(error, "ENOENT")) return null;
    throw error;
  }
}

export function readProtectedJson<S extends z.ZodType>(path: string, schema: S): z.output<S> | null {
  try {
    const fd = openIfPresent(protectedPath(path));
    if (fd === null) return null;
    try {
      if (fstatSync(fd).size > MAX_FILE_BYTES) throw new ProtectedFileError();
      const parsed = schema.safeParse(JSON.parse(readFileSync(fd, "utf8")));
      if (!parsed.success) throw new ProtectedFileError();
      return parsed.data;
    } finally {
      closeSync(fd);
    }
  } catch {
    throw new ProtectedFileError();
  }
}

export function writeProtectedJson(path: string, value: unknown): void {
  try {
    const target = protectedPath(path);
    const existing = openIfPresent(target);
    if (existing !== null) closeSync(existing);

    const directory = dirname(target);
    const temporary = join(directory, `.chatgpt-${randomUUID()}.tmp`);
    const fd = openSync(temporary, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL, 0o600);
    try {
      try {
        writeFileSync(fd, JSON.stringify(value) + "\n");
        fsyncSync(fd);
      } finally {
        closeSync(fd);
      }
      renameSync(temporary, target);
      const directoryFd = openSync(directory, constants.O_RDONLY | constants.O_DIRECTORY);
      try {
        fsyncSync(directoryFd);
      } catch (error) {
        if (process.platform !== "darwin" || (!hasCode(error, "EINVAL") && !hasCode(error, "ENOTSUP"))) throw error;
      } finally {
        closeSync(directoryFd);
      }
    } finally {
      rmSync(temporary, { force: true });
    }
  } catch {
    throw new ProtectedFileError();
  }
}

function openLock(path: string): Database.Database {
  const lockPath = `${path}.lock.sqlite`;
  try {
    const fd = openSync(lockPath, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL, 0o600);
    closeSync(fd);
  } catch (error) {
    if (!hasCode(error, "EEXIST")) throw error;
  }
  closeSync(openProtectedFile(lockPath));
  return new Database(lockPath, { timeout: 0, fileMustExist: true });
}

// Use a separate SQLite file for the OS lock. Only the protected JSON holds
// credentials. The OS releases the lock if a process exits during a refresh.
export async function withCredentialLock<T>(path: string, operation: (target: string) => Promise<T> | T): Promise<T> {
  let target: string;
  try {
    target = protectedPath(path);
  } catch {
    throw new ProtectedFileError();
  }
  const deadline = performance.now() + 15_000;
  let db: Database.Database;
  while (true) {
    try {
      db = openLock(target);
      try {
        db.exec("BEGIN IMMEDIATE");
        break;
      } catch (error) {
        db.close();
        throw error;
      }
    } catch (error) {
      if (!hasCode(error, "SQLITE_BUSY") || performance.now() >= deadline) throw new ProtectedFileError();
      await delay(50);
    }
  }
  try {
    return await operation(target);
  } finally {
    db.close();
  }
}

export async function initializeHostId(path: string): Promise<string> {
  return withCredentialLock(path, (target) => {
    const existing = readProtectedJson(target, hostId);
    if (existing) return existing;
    const value = `urn:uuid:${randomUUID()}`;
    writeProtectedJson(target, value);
    return value;
  });
}
