import { describe, expect, it } from "vitest";
import {
  failedPage,
  failureAdvice,
  failureLead,
  loadFailureFrom,
  offersRetry,
} from "./load-failure";

describe("loadFailureFrom", () => {
  it("names no answer at all by whether the browser is online", () => {
    expect(loadFailureFrom(null)).toBe("server");
    expect(loadFailureFrom(null, { online: false })).toBe("offline");
  });

  it("maps statuses to what the person can act on", () => {
    expect(loadFailureFrom(401)).toBe("signedOut");
    expect(loadFailureFrom(404)).toBe("notFound");
    expect(loadFailureFrom(410)).toBe("notFound");
    expect(loadFailureFrom(408)).toBe("timeout");
    expect(loadFailureFrom(504)).toBe("timeout");
    expect(loadFailureFrom(500)).toBe("server");
    expect(loadFailureFrom(503)).toBe("server");
  });

  it("treats a missing page every account has as Coach's fault", () => {
    expect(loadFailureFrom(404, { canBeMissing: false })).toBe("server");
  });
});

describe("failure sentences", () => {
  it("says what is missing, then what to do, with no status code", () => {
    expect(failureLead("server", "your plans")).toBe("Couldn’t load your plans.");
    expect(failureLead("signedOut", "your plans")).toBe("You’ve been signed out.");
    expect(failureAdvice("offline", "your plans")).toBe("Check your connection and try again.");
    expect(failureAdvice("signedOut", "your plans")).toBe("Sign in again to see your plans.");
    expect(failureAdvice("server", "x")).toMatch(/^Coach isn’t answering\. Try again/);
    expect(failureAdvice("timeout", "x")).toMatch(/^It’s taking too long\. Try again/);
  });

  it("binds “in a moment.” so it never ends a line alone", () => {
    expect(failureAdvice("server", "x").endsWith("Try again in a moment.")).toBe(true);
  });

  it("gives a missing thing the page's own sentence, and no retry", () => {
    expect(failureAdvice("notFound", "x", "This workout was deleted.")).toBe("This workout was deleted.");
    expect(failureAdvice("notFound", "x")).toBe("It isn’t available on Coach yet.");
    expect(offersRetry("notFound")).toBe(false);
    expect(offersRetry("server")).toBe(true);
    expect(offersRetry("offline")).toBe(true);
  });
});

describe("failedPage", () => {
  it("titles the pages that draw their own title, as the app names them", () => {
    expect(failedPage("/")).toEqual({ title: "Today", subject: "today’s readings" });
    expect(failedPage("/plans")).toEqual({ title: "Plans", subject: "your plans" });
    expect(failedPage("/activity")).toEqual({ title: "Activity", subject: "your activity" });
    expect(failedPage("/activity/week")).toEqual({ title: "Activity", subject: "your activity" });
    expect(failedPage("/workouts/abc")).toEqual({ title: "Workout", subject: "this workout" });
    expect(failedPage("/history/hrv").subject).toMatch(/^your .+ history$/);
  });

  it("leaves the title to the shell elsewhere", () => {
    expect(failedPage("/coach")).toEqual({ title: null, subject: "your conversations" });
    expect(failedPage("/settings")).toEqual({ title: null, subject: "your settings" });
    expect(failedPage("/somewhere")).toEqual({ title: null, subject: "this page" });
  });
});
