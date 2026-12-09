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

describe("Weekly review nav entry", () => {
  it("Rail omits it by default and shows it when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Weekly review/ })).toBeNull();
    const linksOff = screen.getAllByRole("link").length;
    unmount();

    render(<Rail showWeekly />);
    expect(screen.getByRole("link", { name: /Weekly review/ })).toHaveAttribute("href", "/weekly");
    expect(screen.getAllByRole("link")).toHaveLength(linksOff + 1);
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Weekly review/ })).toBeNull();
    unmount();

    render(<TabBar showWeekly />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Weekly review/ })).toHaveAttribute("href", "/weekly");
  });
});
