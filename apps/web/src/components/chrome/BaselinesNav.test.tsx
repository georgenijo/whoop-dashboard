import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/",
  useSearchParams: () => new URLSearchParams(),
}));

import Rail from "./Rail";
import TabBar from "./TabBar";
import { titleForPath } from "./TopBar";

afterEach(cleanup);

describe("Baselines nav entry (BASELINES_PAGE)", () => {
  it("Rail omits it by default and shows it when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Baselines/ })).toBeNull();
    unmount();
    render(<Rail showBaselines />);
    expect(screen.getByRole("link", { name: /Baselines/ }).getAttribute("href")).toBe("/baselines");
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Baselines/ })).toBeNull();
    unmount();
    render(<TabBar showBaselines />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Baselines/ }).getAttribute("href")).toBe("/baselines");
  });

  it("titles /baselines", () => {
    expect(titleForPath("/baselines")).toBe("Your baselines");
  });
});
