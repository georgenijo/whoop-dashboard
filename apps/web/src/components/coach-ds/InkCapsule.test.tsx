import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { InkCapsule, InkLink } from "./InkCapsule";

afterEach(cleanup);

describe("InkCapsule", () => {
  it("is a button that runs its action", () => {
    const onClick = vi.fn();
    render(<InkCapsule title="Review with Coach" onClick={onClick} />);
    fireEvent.click(screen.getByRole("button", { name: "Review with Coach" }));
    expect(onClick).toHaveBeenCalledTimes(1);
  });

  it("is a link when given an href", () => {
    render(<InkCapsule title="Review with Coach" href="/coach" />);
    expect(screen.getByRole("link", { name: "Review with Coach" }).getAttribute("href")).toBe("/coach");
  });

  it("can carry one quiet link under it, with a chevron hidden from assistive tech", () => {
    const { container } = render(
      <>
        <InkCapsule title="Review with Coach" href="/coach" />
        <InkLink title="Previous analysis, Dec 3" href="/coach?thread=4" />
      </>,
    );
    expect(screen.getByRole("link", { name: "Previous analysis, Dec 3" })).toBeTruthy();
    expect(container.querySelectorAll("[aria-hidden='true']")).toHaveLength(1);
  });
});
