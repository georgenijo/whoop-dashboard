import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

let pathname = "/";
let search = new URLSearchParams();
vi.mock("next/navigation", () => ({
  usePathname: () => pathname,
  useSearchParams: () => search,
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
}));

import Rail from "./Rail";
import TabBar from "./TabBar";
import TopBar from "./TopBar";
import { PRIMARY, hrefWithRange, isCurrent, moreItems } from "./nav-model";

afterEach(() => {
  cleanup();
  pathname = "/";
  search = new URLSearchParams();
});

describe("the five places", () => {
  it("are Today, Activity, Coach, Plans and Settings, in the iOS tab order", () => {
    expect(PRIMARY.map((p) => [p.label, p.href])).toEqual([
      ["Today", "/"],
      ["Activity", "/workouts"],
      ["Coach", "/coach"],
      ["Plans", "/plans"],
      ["Settings", "/settings"],
    ]);
  });

  it("the rail links to each, with no icons, brand mark or profile block", () => {
    const { container } = render(<Rail />);
    const nav = screen.getByRole("navigation", { name: "Primary navigation" });
    const labels = within(nav)
      .getAllByRole("link")
      .slice(0, 5)
      .map((a) => a.textContent);
    expect(labels).toEqual(["Today", "Activity", "Coach", "Plans", "Settings"]);
    expect(container.querySelector("svg, img")).toBeNull();
    expect(container.textContent).not.toMatch(/George|whoop 4\.0/i);
  });

  it("marks the current place with aria-current, and Today only on / (and the day pages)", () => {
    const { unmount } = render(<Rail />);
    expect(screen.getByRole("link", { name: "Today" }).getAttribute("aria-current")).toBe("page");
    expect(screen.getByRole("link", { name: "Coach" }).getAttribute("aria-current")).toBeNull();
    unmount();
    pathname = "/workouts/abc";
    render(<Rail />);
    expect(screen.getByRole("link", { name: "Activity" }).getAttribute("aria-current")).toBe("page");
    expect(screen.getByRole("link", { name: "Today" }).getAttribute("aria-current")).toBeNull();
  });

  it("isCurrent is exact for Today and prefix-based elsewhere", () => {
    const [today, activity] = PRIMARY;
    expect(isCurrent(today, "/")).toBe(true);
    expect(isCurrent(today, "/day/2026-12-08")).toBe(true);
    expect(isCurrent(today, "/sleep")).toBe(false);
    expect(isCurrent(activity, "/workouts")).toBe(true);
    expect(isCurrent(activity, "/workouts/42")).toBe(true);
    expect(isCurrent(activity, "/workoutsx")).toBe(false);
  });
});

describe("More", () => {
  it("keeps every page that left the primary nav reachable", () => {
    render(<Rail />);
    for (const href of ["/recovery", "/sleep", "/strain", "/stats", "/logs", "/perf"]) {
      expect(screen.getAllByRole("link").some((a) => a.getAttribute("href") === href)).toBe(true);
    }
  });

  it("opens by itself when the current page is in it", () => {
    pathname = "/sleep";
    const { container } = render(<Rail />);
    expect(container.querySelector("details")?.hasAttribute("open")).toBe(true);
  });

  it("lists flag-gated pages only when their flag is on", () => {
    const off = moreItems().map((m) => m.href);
    const on = moreItems({ showWeekly: true, compareEnabled: true, showRecords: true, alerts: { count: 1 } }).map(
      (m) => m.href,
    );
    for (const href of ["/weekly", "/compare", "/records", "/alerts"]) {
      expect(off).not.toContain(href);
      expect(on).toContain(href);
    }
  });

  it("shows the alerts count as a badge, and a quiet dot on More while there are alerts", () => {
    const { container } = render(<Rail alerts={{ count: 3 }} />);
    expect(screen.getByLabelText("3 alerts").textContent).toBe("3");
    expect(container.querySelector("summary > span[aria-hidden='true']")).not.toBeNull();
  });

  it("keeps ?range on the pages that honour it, and never puts one on Today", () => {
    search = new URLSearchParams("range=90d");
    render(<Rail />);
    expect(screen.getByRole("link", { name: "Sleep" }).getAttribute("href")).toBe("/sleep?range=90d");
    expect(screen.getByRole("link", { name: "Today" }).getAttribute("href")).toBe("/");
    expect(hrefWithRange("/", "90d")).toBe("/");
  });
});

describe("the tab bar", () => {
  it("has the same five places as words, and a More button that opens the rest", () => {
    const { container } = render(<TabBar />);
    const bar = screen.getByRole("navigation", { name: "Primary navigation" });
    expect(within(bar).getAllByRole("link").map((a) => a.textContent)).toEqual([
      "Today",
      "Activity",
      "Coach",
      "Plans",
      "Settings",
    ]);
    expect(container.querySelector("svg")).toBeNull();
    expect(screen.queryByRole("dialog")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "More" }));
    expect(screen.getByRole("dialog", { name: "More" })).toBeTruthy();
    expect(within(screen.getByRole("dialog")).getByRole("link", { name: "Recovery" })).toBeTruthy();
  });

  it("closes the sheet when a link in it is chosen", () => {
    render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: "More" }));
    fireEvent.click(within(screen.getByRole("dialog")).getByRole("link", { name: "Sleep" }));
    expect(screen.queryByRole("dialog")).toBeNull();
  });
});

describe("the top bar", () => {
  it("is absent on Today, which draws its own title and date", () => {
    const { container } = render(<TopBar />);
    expect(container.firstChild).toBeNull();
  });

  it("titles other pages and shows the range as words, not a container", () => {
    pathname = "/recovery";
    search = new URLSearchParams("range=14d");
    render(<TopBar />);
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Recovery");
    const group = screen.getByRole("group", { name: "Time range" });
    expect(within(group).getByRole("button", { name: "14d" }).getAttribute("aria-current")).toBe("true");
    expect(within(group).getByRole("button", { name: "30d" }).getAttribute("aria-current")).toBeNull();
  });

  it("has no range on a page that ignores it", () => {
    pathname = "/coach";
    render(<TopBar />);
    expect(screen.queryByRole("group", { name: "Time range" })).toBeNull();
  });
});
