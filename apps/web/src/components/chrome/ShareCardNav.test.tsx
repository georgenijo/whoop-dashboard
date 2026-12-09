import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/",
  useSearchParams: () => new URLSearchParams(),
}));

import Rail from "./Rail";
import TabBar from "./TabBar";

afterEach(cleanup);

const hrefs = () => screen.getAllByRole("link").map((a) => a.getAttribute("href"));

describe("Share today nav entry (SHARE_CARD)", () => {
  it("Rail omits it by default and appends it to the main group when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Share today/ })).toBeNull();
    const before = hrefs();
    unmount();
    render(<Rail showShareCard />);
    expect(screen.getByRole("link", { name: /Share today/ }).getAttribute("href")).toBe("/share/today");
    const after = hrefs();
    expect(after.filter((h) => h !== "/share/today")).toEqual(before);
    // It sits in the main group just ahead of Logs, the first entry that is always there.
    expect(after.indexOf("/share/today")).toBe(after.indexOf("/logs") - 1);
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Share today/ })).toBeNull();
    unmount();
    render(<TabBar showShareCard />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Share today/ }).getAttribute("href")).toBe("/share/today");
  });
});
