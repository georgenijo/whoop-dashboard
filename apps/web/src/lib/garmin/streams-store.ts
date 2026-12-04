import "server-only";
import { createHash } from "node:crypto";
import type { DB } from "@/lib/db/connection";
import { GARMIN_STREAMS_PARSER_VERSION, type ParsedGarminActivity } from "./streams";

// Write path for Garmin original files and derived streams (scoped.test.ts
// allowlists this file: every statement binds `user_id` itself on the caller's
// open write connection). Pure DB logic — no network, no flag checks.

export type StreamsStatus = "ok" | "no_file" | "parse_error";

/** Activities of `userId` that still need their file fetched/derived, newest
 *  first: no streams row yet, or one derived by an older parser. */
export function listActivitiesNeedingStreams(db: DB, userId: number, limit: number): string[] {
  const rows = db
    .prepare(
      `SELECT g.activity_id
       FROM garmin_activities g
       LEFT JOIN garmin_activity_streams s
         ON s.user_id = g.user_id AND s.activity_id = g.activity_id
       WHERE g.user_id = @user_id
         AND (s.activity_id IS NULL OR s.parser_version < @version)
       ORDER BY g.start_utc DESC
       LIMIT @limit`,
    )
    .all({ user_id: userId, version: GARMIN_STREAMS_PARSER_VERSION, limit }) as {
    activity_id: string;
  }[];
  return rows.map((r) => r.activity_id);
}

export function countActivitiesNeedingStreams(db: DB, userId: number): number {
  const row = db
    .prepare(
      `SELECT COUNT(*) AS c
       FROM garmin_activities g
       LEFT JOIN garmin_activity_streams s
         ON s.user_id = g.user_id AND s.activity_id = g.activity_id
       WHERE g.user_id = @user_id
         AND (s.activity_id IS NULL OR s.parser_version < @version)`,
    )
    .get({ user_id: userId, version: GARMIN_STREAMS_PARSER_VERSION }) as { c: number };
  return row.c;
}

export function getStoredActivityFile(
  db: DB,
  userId: number,
  activityId: string,
): { format: "zip" | "fit"; bytes: Buffer } | null {
  const row = db
    .prepare(
      "SELECT format, bytes FROM garmin_activity_files WHERE activity_id = ? AND user_id = ?",
    )
    .get(activityId, userId) as { format: string; bytes: Buffer } | undefined;
  if (!row || (row.format !== "zip" && row.format !== "fit")) return null;
  return { format: row.format, bytes: Buffer.from(row.bytes) };
}

export function saveActivityFile(
  db: DB,
  userId: number,
  activityId: string,
  format: "zip" | "fit",
  bytes: Buffer,
): void {
  db.prepare(
    `INSERT INTO garmin_activity_files
       (user_id, activity_id, format, bytes, sha256, size_bytes, fetched_at)
     VALUES (@user_id, @activity_id, @format, @bytes, @sha256, @size_bytes, @fetched_at)
     ON CONFLICT(user_id, activity_id) DO UPDATE SET
       format = excluded.format,
       bytes = excluded.bytes,
       sha256 = excluded.sha256,
       size_bytes = excluded.size_bytes,
       fetched_at = excluded.fetched_at`,
  ).run({
    user_id: userId,
    activity_id: activityId,
    format,
    bytes,
    sha256: createHash("sha256").update(bytes).digest("hex"),
    size_bytes: bytes.length,
    fetched_at: new Date().toISOString(),
  });
}

export function saveParsedStreams(
  db: DB,
  userId: number,
  activityId: string,
  parsed: ParsedGarminActivity,
): void {
  writeStreamsRow(db, userId, activityId, {
    status: "ok",
    error: null,
    record_count: parsed.record_count,
    series: parsed.series ? JSON.stringify(parsed.series) : null,
    route: parsed.route ? JSON.stringify(parsed.route) : null,
    laps: JSON.stringify(parsed.laps),
    session: parsed.session ? JSON.stringify(parsed.session) : null,
  });
}

/** Tombstone: this activity has no usable file (404, or undecodable). Stops the
 *  next sync tick from re-downloading it until the parser version changes. */
export function saveStreamsFailure(
  db: DB,
  userId: number,
  activityId: string,
  status: Exclude<StreamsStatus, "ok">,
  error: string,
): void {
  writeStreamsRow(db, userId, activityId, {
    status,
    error: error.slice(0, 300),
    record_count: null,
    series: null,
    route: null,
    laps: null,
    session: null,
  });
}

function writeStreamsRow(
  db: DB,
  userId: number,
  activityId: string,
  v: {
    status: StreamsStatus;
    error: string | null;
    record_count: number | null;
    series: string | null;
    route: string | null;
    laps: string | null;
    session: string | null;
  },
): void {
  db.prepare(
    `INSERT INTO garmin_activity_streams
       (user_id, activity_id, parser_version, status, error, record_count,
        series, route, laps, parsed_at, session)
     VALUES
       (@user_id, @activity_id, @parser_version, @status, @error, @record_count,
        @series, @route, @laps, @parsed_at, @session)
     ON CONFLICT(user_id, activity_id) DO UPDATE SET
       parser_version = excluded.parser_version,
       status = excluded.status,
       error = excluded.error,
       record_count = excluded.record_count,
       series = excluded.series,
       route = excluded.route,
       laps = excluded.laps,
       parsed_at = excluded.parsed_at,
       session = excluded.session`,
  ).run({
    user_id: userId,
    activity_id: activityId,
    parser_version: GARMIN_STREAMS_PARSER_VERSION,
    parsed_at: new Date().toISOString(),
    ...v,
  });
}
