import { afterEach, describe, expect, it } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";

import RecoveryHero from "./RecoveryHero";
import SetupCard from "./SetupCard";

afterEach(cleanup);

describe("RecoveryHero", () => {
  it("renders the score ring as before when a score exists", () => {
    render(<RecoveryHero score={72} hrv={55} rhr={52} updatedAt="2026-12-08" />);
    expect(screen.getByRole("img", { name: "Recovery 72 percent" })).toBeTruthy();
  });

  it("Apple Health main device with no score leads with HRV and resting HR", () => {
    render(<RecoveryHero score={null} hrv={48.4} rhr={55} updatedAt="2026-12-08" vitalsOnly />);
    expect(screen.getByTestId("vitals-hero").textContent).toContain("48");
    expect(screen.getByText(/Resting heart rate 55 bpm/)).toBeTruthy();
    expect(screen.queryByRole("img")).toBeNull();
  });

  it("Apple Health main device with no readings says so instead of breaking", () => {
    render(<RecoveryHero score={null} hrv={null} rhr={null} updatedAt={null} vitalsOnly />);
    expect(screen.getByText(/No HRV or resting heart rate/)).toBeTruthy();
  });

  it("without vitalsOnly a null score keeps today's empty ring", () => {
    render(<RecoveryHero score={null} hrv={48} rhr={55} updatedAt={null} />);
    expect(screen.getByText("Connect Whoop to see your recovery score.")).toBeTruthy();
  });
});

describe("SetupCard", () => {
  it("defaults to the Whoop nudge", () => {
    render(<SetupCard />);
    expect(screen.getByText("Connect Whoop →")).toBeTruthy();
  });

  it("choose-device mode explains main devices and links to Devices", () => {
    render(<SetupCard mode="choose-device" />);
    expect(screen.getByText("Choose your main device")).toBeTruthy();
    expect(screen.getByText("Open Devices →").closest("a")?.getAttribute("href")).toBe("/settings#devices");
  });
});
