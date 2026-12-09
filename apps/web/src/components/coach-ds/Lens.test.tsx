import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import Lens from "./Lens";

afterEach(cleanup);

const OPTIONS = [
  { value: "30d", label: "30 days" },
  { value: "90d", label: "90 days" },
  { value: "year", label: "Year" },
];

describe("Lens", () => {
  it("renders one button per option and marks the selected one with aria-current", () => {
    render(<Lens label="Range" options={OPTIONS} selected="90d" />);
    const group = screen.getByRole("group", { name: "Range" });
    expect(group.querySelectorAll("button")).toHaveLength(3);
    expect(screen.getByRole("button", { name: "90 days" }).getAttribute("aria-current")).toBe("true");
    expect(screen.getByRole("button", { name: "30 days" }).getAttribute("aria-current")).toBeNull();
  });

  it("sets the selected word semibold and the others regular", () => {
    render(<Lens label="Range" options={OPTIONS} selected="30d" />);
    expect(screen.getByRole("button", { name: "30 days" }).className).toMatch(/lensSelected/);
    expect(screen.getByRole("button", { name: "Year" }).className).not.toMatch(/lensSelected/);
  });

  it("reports a choice", () => {
    const onSelect = vi.fn();
    render(<Lens label="Range" options={OPTIONS} selected="30d" onSelect={onSelect} />);
    fireEvent.click(screen.getByRole("button", { name: "Year" }));
    expect(onSelect).toHaveBeenCalledWith("year");
  });

  it("renders real links when options carry an href", () => {
    render(
      <Lens
        label="Range"
        selected="30d"
        options={[
          { value: "30d", label: "30 days", href: "?range=30d" },
          { value: "90d", label: "90 days", href: "?range=90d" },
        ]}
      />,
    );
    expect(screen.getByRole("link", { name: "90 days" }).getAttribute("href")).toBe("?range=90d");
    expect(screen.getByRole("link", { name: "30 days" }).getAttribute("aria-current")).toBe("true");
  });
});
