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

describe("Data health nav entry (DATA_HEALTH)", () => {
  it("Rail omits it by default and shows it before Logs when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Data health/ })).toBeNull();
    const before = hrefs();
    unmount();
    render(<Rail showDataHealth />);
    expect(screen.getByRole("link", { name: /Data health/ }).getAttribute("href")).toBe("/data-health");
    const after = hrefs();
    expect(after.filter((h) => h !== "/data-health")).toEqual(before);
    expect(after.indexOf("/data-health")).toBe(after.indexOf("/logs") - 1);
  });

  it("composes with the health report entry", () => {
    render(<Rail showDataHealth showReport />);
    const after = hrefs();
    // The More group: the report, then data health, then the housekeeping pages.
    const order = ["/report", "/data-health", "/logs", "/perf"];
    expect(after.filter((h) => order.includes(h!))).toEqual(order);
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Data health/ })).toBeNull();
    unmount();
    render(<TabBar showDataHealth />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Data health/ }).getAttribute("href")).toBe("/data-health");
  });
});
