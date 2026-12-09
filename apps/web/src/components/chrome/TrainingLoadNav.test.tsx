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

describe("Training Load nav entry (TRAINING_LOAD)", () => {
  it("Rail omits it by default and shows it when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /^Load$/ })).toBeNull();
    unmount();
    render(<Rail showTrainingLoad />);
    expect(screen.getByRole("link", { name: /^Load$/ }).getAttribute("href")).toBe("/load");
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /^Load$/ })).toBeNull();
    unmount();
    render(<TabBar showTrainingLoad />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /^Load$/ }).getAttribute("href")).toBe("/load");
  });
});
