import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/compare",
  useSearchParams: () => new URLSearchParams(),
}));

import Rail from "./Rail";
import TabBar from "./TabBar";

describe("Compare nav entry (PERIOD_COMPARE)", () => {
  afterEach(cleanup);
  it("is absent from the sidebar by default", () => {
    render(<Rail />);
    expect(screen.queryByRole("link", { name: /Compare/ })).toBeNull();
  });

  it("appears in the sidebar when enabled", () => {
    render(<Rail compareEnabled />);
    const link = screen.getByRole("link", { name: /Compare/ });
    expect(link.getAttribute("href")).toBe("/compare");
    expect(link.getAttribute("aria-current")).toBe("page");
  });

  it("is absent from the mobile More drawer by default and present when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Compare/ })).toBeNull();
    unmount();
    render(<TabBar compareEnabled />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Compare/ }).getAttribute("href")).toBe("/compare");
  });
});
