"""Reference values for landform-shape.test.ts.

A line-by-line transcription of apps/ios/Sources/Shared/LandformShape.swift
(`LandformShape.make`, `smoothed`, `knots`, `catmullRomSegments`, `Scale`),
written without looking at the TypeScript port, so the test pins the web math
against the Swift algorithm instead of against itself. There is no Swift
toolchain on the Linux dev machines; this is the stand-in.

Run `python3 landform_reference.py` and paste the printed JSON into the
EXPECTED constants of the test if the fixtures there ever change.
"""
import json
import math

MIN_SAMPLES = 3
MIN_KNOT_SPACING = 9.0
LATEST_PULL = [1, 0.62, 0.32, 0.12]
PAD_BELOW = 0.12
PAD_ABOVE = 0.06


def knots(first, last, stride):
    days = [last]
    day = last - stride
    while day > first:
        days.append(day)
        day -= stride
    if last > first:
        if days and days[-1] - first < stride and len(days) > 1:
            days.pop()
        days.append(first)
    return list(reversed(days))


def smoothed(samples, x, first, last, sigma):
    reach = sigma * 4.5
    weights = 0.0
    total = 0.0

    def add(position, value):
        nonlocal weights, total
        d = position - x
        if abs(d) > reach:
            return
        w = math.exp(-(d * d) / (2 * sigma * sigma))
        weights += w
        total += w * value

    for day, value in samples:
        add(day, value)
        add(2 * first - day, value)
        add(2 * last - day, value)
    if weights > 1e-12:
        return total / weights
    best = None
    for day, value in samples:
        if best is None or abs(day - x) < abs(best[0] - x):
            best = (day, value)
    return best[1] if best else 0.0


def make(samples, days, average, layout, sigma=1.9, partial_last=False):
    by_day = {}
    for day, value in samples:
        if math.isfinite(value) and 0 <= day < max(days, 1):
            by_day[day] = value  # last one wins
    clean = sorted(by_day.items())
    if len(clean) < MIN_SAMPLES or days <= 1:
        return None
    first, last = clean[0], clean[-1]
    step = (layout["nowX"] - layout["startX"]) / (days - 1)
    stride = max(1, math.ceil(MIN_KNOT_SPACING / max(step, 0.001)))
    ramps = partial_last and len(clean) > MIN_SAMPLES
    fitted = clean[:-1] if ramps else clean
    fit_last = fitted[-1]
    knot_days = knots(first[0], fit_last[0], stride)
    trend = [smoothed(fitted, d, first[0], fit_last[0], sigma) for d in knot_days]
    gap = fit_last[1] - smoothed(fitted, fit_last[0], first[0], fit_last[0], sigma)
    if not ramps:
        for i, day in enumerate(knot_days):
            back = fit_last[0] - day
            if back < len(LATEST_PULL):
                trend[i] += gap * LATEST_PULL[back]
    if ramps:
        knot_days.append(last[0])
        trend.append(last[1])
    values = trend + ([average] if average is not None else [])
    lo, hi = min(values), max(values)
    rng = hi - lo
    low = lo - rng * PAD_BELOW
    high = hi + rng * PAD_ABOVE

    def y_of(v):
        if high - low < 1e-9:
            thickness = (layout["floor"] + layout["band"]) / 2
        else:
            thickness = layout["floor"] + (v - low) / (high - low) * (layout["band"] - layout["floor"])
        return layout["height"] - thickness

    points = [(layout["startX"] + d * step, y_of(v)) for d, v in zip(knot_days, trend)]
    n = len(points)
    segments = []
    for i in range(n - 1):
        p1, p2 = points[i], points[i + 1]
        p0 = points[i - 1] if i > 0 else p1
        p3 = points[i + 2] if i + 2 < n else (p2[0] + (p2[0] - p1[0]), p2[1])
        segments.append({
            "c1": (p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6),
            "c2": (p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6),
            "end": p2,
        })
    return {
        "knotDays": knot_days,
        "trend": trend,
        "points": points,
        "segments": segments,
        "averageY": y_of(average) if average is not None else None,
    }


def bezier(a, b, c, d, t):
    u = 1 - t
    return u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d


def ridge_y(shape, height, x):
    points, segments = shape["points"], shape["segments"]
    if x <= points[0][0]:
        return points[0][1]
    if x >= points[-1][0]:
        return points[-1][1]
    for i, s in enumerate(segments):
        if x <= s["end"][0]:
            start = points[i]
            lo, hi = 0.0, 1.0
            for _ in range(24):
                mid = (lo + hi) / 2
                if bezier(start[0], s["c1"][0], s["c2"][0], s["end"][0], mid) < x:
                    lo = mid
                else:
                    hi = mid
            t = (lo + hi) / 2
            return bezier(start[1], s["c1"][1], s["c2"][1], s["end"][1], t)
    return points[-1][1]


LAYOUT = {"width": 1000.0, "height": 300.0, "startX": -24.0, "nowX": 900.0, "band": 218.0, "floor": 70.0}

# A 30-day recovery month: gaps on days 4, 11, 12 and 20, a real-looking comb.
MONTH = [
    (0, 62), (1, 48), (2, 71), (3, 55), (5, 83), (6, 39), (7, 66), (8, 90), (9, 44),
    (10, 58), (13, 77), (14, 31), (15, 69), (16, 52), (17, 88), (18, 47), (19, 63),
    (21, 74), (22, 36), (23, 59), (24, 81), (25, 45), (26, 67), (27, 92), (28, 54), (29, 41),
]
# Twelve weeks of running distance, the last week still in progress.
WEEKS = [(0, 12.4), (1, 18.1), (2, 9.6), (3, 22.3), (4, 25.0), (5, 14.2),
         (6, 19.8), (7, 27.5), (8, 31.2), (9, 24.4), (10, 29.9), (11, 6.3)]
# A short window drawn through every reading.
WEEK = [(0, 40), (1, 55), (2, 38), (3, 61), (4, 72), (5, 49), (6, 66)]


def dump(name, shape, probes):
    out = {
        "knotDays": shape["knotDays"],
        "trend": [round(v, 6) for v in shape["trend"]],
        "points": [[round(x, 6), round(y, 6)] for x, y in shape["points"]],
        "averageY": None if shape["averageY"] is None else round(shape["averageY"], 6),
        "ridge": {str(x): round(ridge_y(shape, LAYOUT["height"], x), 6) for x in probes},
    }
    print(name, json.dumps(out))


if __name__ == "__main__":
    dump("MONTH", make(MONTH, 30, 58.2, LAYOUT, sigma=1.9), [-100, 0, 137.5, 450, 612.3, 899, 950])
    dump("MONTH_DAILY_SIGMA", make(MONTH, 30, None, LAYOUT, sigma=0.8), [100, 500, 880])
    dump("WEEKS", make(WEEKS, 12, 20.5, {**LAYOUT, "width": 800.0, "nowX": 700.0}, sigma=1.3, partial_last=True),
         [0, 200, 640, 700])
    dump("EXACT", make(WEEK, 7, 54.4, {**LAYOUT, "width": 400.0, "nowX": 380.0}, sigma=0.05), [-24, 40, 150, 380])
