import { describe, expect, it } from "vitest";
import { accountRow, instructionsPreview, maskedEmail, relativeAgo, syncDetail, syncTime } from "./settings-format";

describe("the Account row", () => {
  it("hides the address behind its first letter", () => {
    expect(maskedEmail("alex.rivera@icloud.com")).toBe("a•••@icloud.com");
    expect(maskedEmail("no-at-sign")).toBe("no-at-sign");
    expect(maskedEmail("@example.com")).toBe("@example.com");
  });

  it("names the account, and says so when Apple hid the email", () => {
    expect(accountRow("alex.rivera@icloud.com")).toEqual({ title: "Signed in with Apple", detail: "a•••@icloud.com" });
    expect(accountRow(" x7q2@PrivateRelay.AppleID.com ")).toEqual({
      title: "Signed in with Apple",
      detail: "Your email is hidden from Coach",
    });
    expect(accountRow(null)).toEqual({ title: "Signed in with Apple", detail: null });
    expect(accountRow("  ")).toEqual({ title: "Signed in with Apple", detail: null });
  });
});

describe("the Instructions row", () => {
  it("quotes the saved text on one line, cut at 90 characters", () => {
    expect(instructionsPreview("")).toBeNull();
    expect(instructionsPreview("  \n \n")).toBeNull();
    expect(instructionsPreview("Keep answers short.\n\n  Mention my HRV.  ")).toBe("“Keep answers short. Mention my HRV.”");
    expect(instructionsPreview("a".repeat(89) + " bcd")).toBe(`“${"a".repeat(89)}…”`);
  });
});

describe("the Sync now row", () => {
  const now = new Date(2026, 11, 10, 9, 30);

  it("says how long ago, coarser as it gets older", () => {
    const ago = (minutes: number) => new Date(now.getTime() - minutes * 60000).toISOString();
    expect(relativeAgo(ago(0), now)).toBe("just now");
    expect(relativeAgo(ago(5), now)).toBe("5 min ago");
    expect(relativeAgo(ago(180), now)).toBe("3 hr ago");
    expect(relativeAgo(ago(2 * 24 * 60), now)).toBe("2d ago");
    expect(relativeAgo("not a time", now)).toBe("not a time");
  });

  it("says the day as today, yesterday or a date", () => {
    expect(syncTime(new Date(2026, 11, 10, 8, 21), now)).toBe("Today 8:21 AM");
    expect(syncTime(new Date(2026, 11, 9, 18, 40), now)).toBe("Yesterday 6:40 PM");
    expect(syncTime(new Date(2026, 10, 9, 8, 21), now)).toBe("Nov 9, 8:21 AM");
  });

  it("says what the sync did, else when the last one ran", () => {
    const at = new Date(2026, 11, 10, 9, 29);
    expect(syncDetail({ kind: "ok", records: 12, at }, null, now)).toBe("Today 9:29 AM, 12 records updated");
    expect(syncDetail({ kind: "ok", records: 1, at }, null, now)).toBe("Today 9:29 AM, 1 record updated");
    expect(syncDetail({ kind: "skipped", at }, null, now)).toBe("Today 9:29 AM, already up to date");
    expect(syncDetail({ kind: "nothing", message: "Connect Whoop or Garmin to sync here." }, null, now))
      .toBe("Connect Whoop or Garmin to sync here.");
    const last = new Date(2026, 11, 9, 18, 40).toISOString();
    expect(syncDetail(null, last, now)).toBe("Last sync Yesterday 6:40 PM");
    // A failed sync keeps the last good one.
    expect(syncDetail({ kind: "error" }, last, now)).toBe("Last sync Yesterday 6:40 PM");
    expect(syncDetail(null, null, now)).toBe("No sync yet");
  });
});
