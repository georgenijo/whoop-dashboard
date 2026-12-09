import { cleanup, render } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { Hero } from "./Screen";

afterEach(cleanup);

const chars = (container: HTMLElement) =>
  (container.querySelector("p[aria-label]") as HTMLElement).style.getPropertyValue("--hero-chars");

describe("Hero", () => {
  it("tells the stylesheet how wide the figure is in digits, so a long one can step down on a phone", () => {
    const long = render(<Hero figure="12,549" lead="Steps a day, this week." />);
    expect(chars(long.container)).toBe("6");
    cleanup();
    const withUnit = render(<Hero figure="6.6" unit="mi" lead="This week." />);
    expect(Number(chars(withUnit.container))).toBeCloseTo(3.84);
  });
});
