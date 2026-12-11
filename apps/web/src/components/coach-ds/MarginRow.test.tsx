import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import MarginRow from "./MarginRow";

afterEach(cleanup);

describe("MarginRow", () => {
  it("shows the figure with its unit, the label and the note", () => {
    render(<MarginRow figure={{ value: "6.1", unit: "h" }} label="Sleep" note="Against a need of 8.2 h" />);
    expect(screen.getByText("6.1")).toBeTruthy();
    expect(screen.getByText("h")).toBeTruthy();
    expect(screen.getByText("Sleep")).toBeTruthy();
    expect(screen.getByText("Against a need of 8.2 h")).toBeTruthy();
  });

  it("is a plain block without separators, icons or a chevron by default", () => {
    const { container } = render(<MarginRow figure={{ value: "42" }} label="Steps" />);
    expect(container.querySelector("svg, img, hr")).toBeNull();
    expect(container.firstElementChild?.tagName).toBe("DIV");
    expect(container.textContent).not.toContain("›");
  });

  it("shows a trailing chevron only when asked, hidden from assistive tech", () => {
    const { container } = render(<MarginRow figure={{ value: "—" }} label="Units" chevron />);
    const chevron = container.querySelector("[aria-hidden='true']");
    expect(chevron?.textContent).toBe("›");
  });

  it("renders a link row and a button row", () => {
    const onClick = vi.fn();
    const { rerender } = render(<MarginRow figure={{ value: "28" }} label="HRV" href="/recovery" />);
    expect(screen.getByRole("link").getAttribute("href")).toBe("/recovery");
    rerender(<MarginRow figure={{ value: "28" }} label="HRV" onClick={onClick} />);
    fireEvent.click(screen.getByRole("button"));
    expect(onClick).toHaveBeenCalledTimes(1);
  });

  it("supports a date as the figure and a blank figure that keeps the column", () => {
    const { container, rerender } = render(<MarginRow figure={{ date: "Dec 3" }} label="Long run" />);
    expect(screen.getByText("Dec 3")).toBeTruthy();
    rerender(<MarginRow figure={{ blank: true }} label="Easy run" />);
    const blank = container.querySelector("[aria-hidden='true']");
    expect(blank).not.toBeNull();
  });

  it("sets a hard session's label bold, a quiet one regular, and a run row in the run color", () => {
    const { rerender } = render(<MarginRow figure={{ value: "7.2", unit: "mi" }} label="Two runs" emphasized tone="run" />);
    const label = screen.getByText("Two runs");
    expect(label.className).toMatch(/labelEmphasized/);
    expect(label.className).toMatch(/labelRun/);
    rerender(<MarginRow figure={{ value: "—" }} label="Rest" quiet />);
    expect(screen.getByText("Rest").className).toMatch(/labelQuiet/);
  });

  it("shows label suffix and trailing metadata on the label's line", () => {
    render(<MarginRow figure={{ value: "10" }} label="Run" labelSuffix="Longest run yet" trailing="strain 18.3" />);
    expect(screen.getByText("Longest run yet")).toBeTruthy();
    expect(screen.getByText("strain 18.3")).toBeTruthy();
  });

  it("marks the current row of a list for assistive tech, whichever element it is", () => {
    const { container, rerender } = render(<MarginRow figure={{ date: "Dec 3" }} label="Thread" current onClick={() => {}} />);
    expect(container.querySelector("button")).toHaveAttribute("aria-current", "true");
    rerender(<MarginRow figure={{ date: "Dec 3" }} label="Thread" current />);
    expect(container.firstElementChild).toHaveAttribute("aria-current", "true");
    rerender(<MarginRow figure={{ date: "Dec 3" }} label="Thread" />);
    expect(container.firstElementChild).not.toHaveAttribute("aria-current");
  });

  it("marks the row whose series stands in front on the ground, for the eye only", () => {
    const { rerender } = render(<MarginRow figure={{ value: "48", unit: "ms" }} label="Heart rate variability" />);
    expect(screen.queryByTestId("row-mark")).toBeNull();
    rerender(<MarginRow figure={{ value: "48", unit: "ms" }} label="Heart rate variability" marked />);
    expect(screen.getByTestId("row-mark").getAttribute("aria-hidden")).toBe("true");
    expect(screen.getByText("Heart rate variability")).toBeTruthy();
  });
});
