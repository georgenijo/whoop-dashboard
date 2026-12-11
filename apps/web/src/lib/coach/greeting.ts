/**
 * The one line a new conversation opens on: the time of day, and the
 * person's first name when it is known. Mirrors the iOS app's `ChatGreeting`
 * (apps/ios/Sources/ChatGreeting.swift).
 */

export type DayPart = "morning" | "afternoon" | "evening" | "late";

/** 5 to 11 is morning, 12 to 16 afternoon, 17 to 21 evening; the rest of the night is late. */
export function dayPart(hour: number): DayPart {
  if (hour >= 5 && hour < 12) return "morning";
  if (hour >= 12 && hour < 17) return "afternoon";
  if (hour >= 17 && hour < 22) return "evening";
  return "late";
}

/** The first word of a name, or null when there is nothing to call them. */
export function firstName(name: string | null | undefined): string | null {
  return name?.trim().split(/\s+/)[0] || null;
}

export function greetingLine(hour: number, name?: string | null): string {
  const part = dayPart(hour);
  const first = firstName(name);
  if (!first) {
    return {
      morning: "Good morning.",
      afternoon: "Good afternoon.",
      evening: "Good evening.",
      late: "Up late?",
    }[part];
  }
  return {
    morning: `Morning, ${first}.`,
    afternoon: `Afternoon, ${first}.`,
    evening: `Evening, ${first}.`,
    late: `Up late, ${first}?`,
  }[part];
}

/** The hour (0 to 23) at `date` in `timeZone`, or in the runtime's own zone. */
export function hourIn(date: Date, timeZone?: string): number {
  try {
    const hour = new Intl.DateTimeFormat("en-US", {
      hour: "numeric",
      hourCycle: "h23",
      timeZone,
    }).format(date);
    return Number(hour) % 24;
  } catch {
    return date.getHours();
  }
}
