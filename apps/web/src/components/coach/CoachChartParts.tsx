/** A presentation-block number with its unit, or "Not available". */
export function formatBlockNumber(value: number | null, unit = ""): string {
  if (value === null) return "Not available";
  return `${value.toLocaleString("en-US")}${unit === "%" ? "%" : unit ? ` ${unit}` : ""}`;
}
