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

describe("Health Alerts nav entry", () => {
  it("Rail omits it unless the server passes alerts", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Alerts/ })).toBeNull();
    unmount();
    render(<Rail alerts={{ count: 0 }} />);
    expect(screen.getByRole("link", { name: "Alerts" })).toHaveAttribute("href", "/alerts");
    expect(document.querySelector(".sb-badge")).toBeNull();
  });

  it("Sidebar shows a count badge when there are watch/act alerts", () => {
    render(<Rail alerts={{ count: 2 }} />);
    expect(screen.getByLabelText("2 alerts")).toHaveTextContent("2");
  });

  it("TabBar adds Alerts to the More drawer only when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: "Alerts" })).toBeNull();
    unmount();
    render(<TabBar alerts={{ count: 0 }} />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: "Alerts" })).toHaveAttribute("href", "/alerts");
  });
});
