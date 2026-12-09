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

describe("Records nav entry (RECORDS_PAGE)", () => {
  it("Rail omits it by default and shows it when enabled", () => {
    const { unmount } = render(<Rail />);
    expect(screen.queryByRole("link", { name: /Records/ })).toBeNull();
    unmount();
    render(<Rail showRecords />);
    expect(screen.getByRole("link", { name: /Records/ }).getAttribute("href")).toBe("/records");
  });

  it("TabBar More sheet omits it by default and shows it when enabled", () => {
    const { unmount } = render(<TabBar />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.queryByRole("link", { name: /Records/ })).toBeNull();
    unmount();
    render(<TabBar showRecords />);
    fireEvent.click(screen.getByRole("button", { name: /More/ }));
    expect(screen.getByRole("link", { name: /Records/ }).getAttribute("href")).toBe("/records");
  });
});
