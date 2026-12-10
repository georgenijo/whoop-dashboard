import { addDays } from "@/lib/analytics/calendarDate";

const month = (day: string) => {
  const [y, m, d] = day.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString("en-US", { timeZone: "UTC", month: "long" });
};

/**
 * The title of a calendar week (Monday to Sunday) that starts on `monday`
 * (`YYYY-MM-DD`): "November 23 to 29", or "November 30 to December 6" when the
 * week crosses a month.
 */
export function weekTitle(monday: string): string {
  const sunday = addDays(monday, 6);
  const startDay = Number(monday.slice(8, 10));
  const endDay = Number(sunday.slice(8, 10));
  const sameMonth = monday.slice(0, 7) === sunday.slice(0, 7);
  return sameMonth
    ? `${month(monday)} ${startDay} to ${endDay}`
    : `${month(monday)} ${startDay} to ${month(sunday)} ${endDay}`;
}
