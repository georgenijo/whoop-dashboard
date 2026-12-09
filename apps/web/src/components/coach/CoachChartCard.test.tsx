import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import type { ChartBlock } from "@/lib/coach/presentation";
import CoachChartCard from "./CoachChartCard";

afterEach(cleanup);

function block(over: Partial<ChartBlock> = {}): ChartBlock {
  return {
    version: 1,
    type: "chart",
    fallback: "Recovery was 40, 52, 61, 47 and 58 percent.",
    title: "Recovery, last 5 days",
    labels: ["Dec 4", "Dec 5", "Dec 6", "Dec 7", "Today"],
    series: [{ id: "recovery", label: "Recovery", unit: "%", kind: "line", values: [40, 52, 61, 47, 58] }],
    references: [],
    anomalies: [],
    ...over,
  };
}

describe("CoachChartCard", () => {
  it("draws the ridge as a landform with exact ends, an average key and no table switch", () => {
    const { container } = render(<CoachChartCard block={block()} width={640} />);
    expect(screen.getByRole("img", { name: /^Recovery, last 5 days\. Recovery was 40/ })).toBeInTheDocument();
    expect(screen.getByText("Average, 52")).toBeInTheDocument();
    expect(screen.getByText("Dec 4")).toBeInTheDocument();
    expect(screen.getByText("Today")).toBeInTheDocument();
    expect(screen.queryByRole("button")).toBeNull();
    expect(container.querySelector("linearGradient")).toBeNull();
    // Recovery stands on the state color of its latest reading (58 is moderate).
    expect(screen.getByTestId("landform-fill").getAttribute("fill")).toBe("var(--state-moderate)");
  });

  it("stands any other chart on neutral ground", () => {
    render(
      <CoachChartCard
        block={block({
          title: "Sleep, last 5 nights",
          series: [{ id: "s", label: "Sleep", unit: "hours", kind: "bar", values: [6, 7, 8, 5, 7] }],
        })}
        width={640}
      />,
    );
    expect(screen.getByTestId("landform-fill").getAttribute("fill")).toBe("var(--ground)");
  });

  it("uses the chart's own reference as the dotted line", () => {
    render(<CoachChartCard block={block({ references: [{ label: "30-day average", value: 57, unit: "%" }] })} width={640} />);
    expect(screen.getByText("30-day average, 57")).toBeInTheDocument();
  });

  it("keeps every series, reference and note accessible under a multi-series plot", () => {
    render(<CoachChartCard block={block({
      title: "Sleep and recovery",
      labels: ["Mon", "Tue", "Wed"],
      series: [
        { id: "sleep", label: "Sleep", unit: "hours", kind: "line", values: [6, 7, 8] },
        { id: "recovery", label: "Recovery", unit: "%", kind: "line", values: [40, 52, 61] },
      ],
      references: [{ label: "Sleep target", value: 8, unit: "hours" }, { label: "Baseline", value: 55, unit: "%" }],
      anomalies: [{ index: 1, label: "Late bedtime" }],
    })} width={640} />);
    expect(screen.getByRole("img", { name: /^Sleep and recovery\./ })).toBeInTheDocument();
    expect(screen.getByText("Sleep · Average, 7")).toBeInTheDocument();
    expect(screen.getByTestId("landform-fill").getAttribute("fill")).toBe("var(--ground)");
    fireEvent.click(screen.getByText("View data"));
    const table = within(screen.getByRole("table", { name: "Sleep and recovery" }));
    expect(table.getByRole("columnheader", { name: "Recovery (%)" })).toBeInTheDocument();
    expect(table.getByRole("row", { name: "Tue 7 52 Late bedtime" })).toBeInTheDocument();
    expect(screen.getByText("Baseline, 55%")).toBeInTheDocument();
  });

  it("is a table, with the text alternative, when there are fewer than three readings", () => {
    render(
      <CoachChartCard
        block={block({
          labels: ["Mon", "Tue"],
          series: [{ id: "recovery", label: "Recovery", unit: "%", kind: "line", values: [40, 52] }],
        })}
      />,
    );
    expect(screen.getByRole("table", { name: "Recovery, last 5 days" })).toBeInTheDocument();
    expect(screen.getByRole("columnheader", { name: "Recovery (%)" })).toBeInTheDocument();
    expect(screen.getByRole("rowheader", { name: "Tue" })).toBeInTheDocument();
    expect(screen.getByRole("cell", { name: "52" })).toBeInTheDocument();
  });
});
