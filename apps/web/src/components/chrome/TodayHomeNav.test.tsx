import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({
  usePathname: () => "/",
  useSearchParams: () => new URLSearchParams(),
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
}));

import Sidebar from "./Sidebar";
import BottomNav from "./BottomNav";
import TopBar, { titleForPath } from "./TopBar";

afterEach(cleanup);

describe("Today home chrome (TODAY_HOME)", () => {
  it("labels the home entry Overview by default and Today when enabled", () => {
    const { unmount } = render(<Sidebar />);
    expect(screen.getByRole("link", { name: /Overview/ }).getAttribute("href")).toBe("/");
    expect(screen.queryByRole("link", { name: /^Today$/ })).toBeNull();
    unmount();
    render(<Sidebar todayHome />);
    expect(screen.getByRole("link", { name: /Today/ }).getAttribute("href")).toBe("/");
    expect(screen.queryByRole("link", { name: /Overview/ })).toBeNull();
  });

  it("relabels the BottomNav home tab", () => {
    const { unmount } = render(<BottomNav />);
    expect(screen.getByRole("link", { name: /Overview/ })).toBeTruthy();
    unmount();
    render(<BottomNav todayHome />);
    expect(screen.getByRole("link", { name: /Today/ }).getAttribute("href")).toBe("/");
    expect(screen.queryByRole("link", { name: /Overview/ })).toBeNull();
  });

  it("titles / as Today only when enabled; other routes are unchanged", () => {
    expect(titleForPath("/")).toBe("Overview");
    expect(titleForPath("/", true)).toBe("Today");
    expect(titleForPath("/sleep", true)).toBe("Sleep");
    expect(titleForPath("/nope/x", true)).toBe("Overview");
  });

  it("drops the range picker on the Today home, keeps it on the overview", () => {
    const { unmount } = render(<TopBar />);
    expect(screen.getByRole("tablist", { name: "Time range" })).toBeTruthy();
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Overview");
    unmount();
    render(<TopBar todayHome />);
    expect(screen.queryByRole("tablist", { name: "Time range" })).toBeNull();
    expect(screen.getByRole("heading", { level: 1 }).textContent).toBe("Today");
  });
});
