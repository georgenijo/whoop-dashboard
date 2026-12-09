import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import WeekHeading from "./WeekHeading";

afterEach(cleanup);

describe("WeekHeading", () => {
  it("is a heading, then a sentence with a semibold clause, then a quiet line", () => {
    const { container } = render(
      <WeekHeading
        title="November 23 to 29"
        lead="3 runs, 14.2 mi."
        rest="Your longest week since July."
        quiet="Recovery averaged 61, sleep 7.4 h."
      />,
    );
    expect(screen.getByRole("heading", { level: 2, name: "November 23 to 29" })).toBeTruthy();
    expect(container.querySelector("strong")?.textContent).toBe("3 runs, 14.2 mi.");
    expect(screen.getByText("Recovery averaged 61, sleep 7.4 h.")).toBeTruthy();
  });

  it("links the title to a history when it has one", () => {
    render(<WeekHeading title="November 23 to 29" href="/history/steps" />);
    expect(screen.getByRole("link", { name: "November 23 to 29" }).getAttribute("href")).toBe("/history/steps");
    expect(screen.getByRole("heading", { level: 2 })).toBeTruthy();
  });

  it("leaves out the lines it has nothing for", () => {
    const { container } = render(<WeekHeading title="November 23 to 29" level={3} />);
    expect(screen.getByRole("heading", { level: 3 })).toBeTruthy();
    expect(container.querySelectorAll("p")).toHaveLength(0);
  });
});
