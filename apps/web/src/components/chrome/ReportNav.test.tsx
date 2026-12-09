import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";

afterEach(cleanup);

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/",
  useSearchParams: () => new URLSearchParams(),
}));

import Rail from "./Rail";
import TabBar from "./TabBar";

describe("Health report nav entry", () => {
  it("Rail omits it by default and shows it when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Health report/ })).toBeNull();
    const linksOff = screen.getAllByRole("link").map((l) => l.getAttribute("href"));
    unmount();

    render(<Rail showReport />);
    expect(screen.getByRole("link", { name: /Health report/ })).toHaveAttribute("href", "/report");
    const linksOn = screen.getAllByRole("link").map((l) => l.getAttribute("href"));
    expect(linksOn.filter((h) => h !== "/report")).toEqual(linksOff);
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Health report/ })).toBeNull();
    unmount();

    render(<TabBar showReport />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Health report/ })).toHaveAttribute("href", "/report");
  });
});
