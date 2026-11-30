// @vitest-environment node
import { describe, expect, it, vi } from "vitest";
import archive from "./__fixtures__/archive-daily.json";
import forecast from "./__fixtures__/forecast-daily.json";
import airQuality from "./__fixtures__/air-quality-hourly.json";
import apiError from "./__fixtures__/error.json";
import {
  NORWOOD_MA,
  buildAirQualityUrl,
  buildArchiveUrl,
  buildForecastUrl,
  fetchOpenMeteoJson,
  isTransientOpenMeteoError,
  parseAirQualityHourly,
  parseWeatherDaily,
} from "./open-meteo";

describe("Open-Meteo URL builders", () => {
  it("archive asks for the daily weather + daylight vars in the location's zone", () => {
    const u = new URL(buildArchiveUrl(NORWOOD_MA, "2026-01-01", "2026-03-31"));
    expect(u.origin + u.pathname).toBe("https://archive-api.open-meteo.com/v1/archive");
    expect(u.searchParams.get("latitude")).toBe("42.1945");
    expect(u.searchParams.get("longitude")).toBe("-71.1995");
    expect(u.searchParams.get("timezone")).toBe("America/New_York");
    expect(u.searchParams.get("start_date")).toBe("2026-01-01");
    expect(u.searchParams.get("end_date")).toBe("2026-03-31");
    expect(u.searchParams.get("daily")).toBe(
      "temperature_2m_max,temperature_2m_min,precipitation_sum,sunrise,sunset,daylight_duration",
    );
    // Keyless API: nothing credential-like in the URL.
    expect(u.search).not.toMatch(/key|token|apikey/i);
  });

  it("forecast covers the last week plus today", () => {
    const u = new URL(buildForecastUrl(NORWOOD_MA));
    expect(u.hostname).toBe("api.open-meteo.com");
    expect(u.searchParams.get("past_days")).toBe("7");
    expect(u.searchParams.get("forecast_days")).toBe("1");
  });

  it("air quality asks for hourly PM2.5 and US AQI", () => {
    const u = new URL(buildAirQualityUrl(NORWOOD_MA, "2026-11-01", "2026-11-03"));
    expect(u.hostname).toBe("air-quality-api.open-meteo.com");
    expect(u.searchParams.get("hourly")).toBe("pm2_5,us_aqi");
  });
});

describe("parseWeatherDaily", () => {
  it("maps the daily arrays and converts daylight seconds to hours", () => {
    const days = parseWeatherDaily(archive);
    expect(days.map((d) => d.date)).toEqual(["2026-11-01", "2026-11-02", "2026-11-03"]);
    expect(days[0]).toEqual({
      date: "2026-11-01",
      temp_min_c: -0.7,
      temp_max_c: 13.8,
      precip_mm: 0,
      // Stored as true UTC instants (local wall time minus utc_offset_seconds).
      sunrise: "2026-11-01T11:17:00Z",
      sunset: "2026-11-01T21:38:00Z",
      daylight_h: 37224.81 / 3600,
    });
  });

  it("drops a day with no weather values (archive not caught up yet)", () => {
    expect(parseWeatherDaily(archive).some((d) => d.date === "2026-11-04")).toBe(false);
  });

  it("drops a partial day (precipitation but no temperatures) instead of caching it as final", () => {
    const partial = {
      utc_offset_seconds: 0,
      daily: {
        time: ["2026-11-05"],
        temperature_2m_max: [null],
        temperature_2m_min: [null],
        precipitation_sum: [0],
        sunrise: [null],
        sunset: [null],
        daylight_duration: [36000],
      },
    };
    expect(parseWeatherDaily(partial)).toEqual([]);
  });

  it("drops a day with temperatures but no daylight (it would otherwise be final with a hole)", () => {
    const noDaylight = {
      utc_offset_seconds: 0,
      daily: {
        time: ["2026-11-06"],
        temperature_2m_max: [10],
        temperature_2m_min: [2],
        precipitation_sum: [0],
        sunrise: [null],
        sunset: [null],
        daylight_duration: [null],
      },
    };
    expect(parseWeatherDaily(noDaylight)).toEqual([]);
  });

  it("undoes the request-time offset Open-Meteo applies across DST", () => {
    // Requested in winter (EST, -5h): July sunrise comes back as 04:11 wall
    // time; the true instant is 09:11Z (05:11 EDT).
    const summer = {
      utc_offset_seconds: -18000,
      daily: {
        time: ["2026-07-01"],
        temperature_2m_max: [28],
        temperature_2m_min: [17],
        precipitation_sum: [0],
        sunrise: ["2026-07-01T04:12"],
        sunset: ["2026-07-01T19:24"],
        daylight_duration: [54750.81],
      },
    };
    expect(parseWeatherDaily(summer)[0]).toMatchObject({
      sunrise: "2026-07-01T09:12:00Z",
      sunset: "2026-07-02T00:24:00Z",
    });
  });

  it("parses the forecast response the same way", () => {
    const days = parseWeatherDaily(forecast);
    expect(days).toHaveLength(8);
    expect(days[7]).toMatchObject({ date: "2026-11-30", temp_min_c: 1.4, precip_mm: 11.2 });
  });

  it("throws on an API error body or a non-weather response", () => {
    expect(() => parseWeatherDaily(apiError)).toThrow(/out of allowed range/);
    expect(() => parseWeatherDaily({ hello: 1 })).toThrow(/no daily block/);
    expect(() => parseWeatherDaily(null)).toThrow();
  });
});

describe("parseAirQualityHourly", () => {
  it("reduces hours to a daily mean PM2.5 and worst-hour AQI", () => {
    const days = parseAirQualityHourly(airQuality);
    expect(days).toHaveLength(3);
    expect(days[0].date).toBe("2026-11-01");
    expect(days[0].pm25_mean).toBeCloseTo((11.4 + 18.4 + 1.4 + 6.0) / 4, 6);
    expect(days[0].us_aqi_max).toBe(48);
    // Null hours are skipped, not counted as zero.
    expect(days[1]).toEqual({ date: "2026-11-02", pm25_mean: 4, us_aqi_max: 22 });
  });

  it("keeps a fully-null day so it is recorded as checked", () => {
    expect(parseAirQualityHourly(airQuality)[2]).toEqual({
      date: "2026-11-03",
      pm25_mean: null,
      us_aqi_max: null,
    });
  });

  it("throws on an error body", () => {
    expect(() => parseAirQualityHourly(apiError)).toThrow(/out of allowed range/);
  });
});

describe("fetchOpenMeteoJson", () => {
  it("returns parsed JSON on 2xx with a timeout signal attached", async () => {
    const fetchImpl = vi.fn(async () => new Response(JSON.stringify(archive), { status: 200 }));
    const body = await fetchOpenMeteoJson("https://example.test/x", fetchImpl);
    expect(body).toEqual(archive);
    const init = (fetchImpl.mock.calls[0] as unknown as [string, RequestInit])[1];
    expect(init.signal).toBeInstanceOf(AbortSignal);
  });

  it("throws with the status and Open-Meteo's reason on non-2xx", async () => {
    const fetchImpl = vi.fn(async () => new Response(JSON.stringify(apiError), { status: 400 }));
    await expect(fetchOpenMeteoJson("https://example.test/x", fetchImpl, 1000, 0)).rejects.toThrow(
      /HTTP 400: Parameter 'start_date'/,
    );
    // A 4xx is the caller's fault: no retry, and not transient.
    expect(fetchImpl).toHaveBeenCalledTimes(1);
    await fetchOpenMeteoJson("https://example.test/x", fetchImpl, 1000, 0).catch((err) =>
      expect(isTransientOpenMeteoError(err)).toBe(false),
    );
  });

  it("retries a 5xx once and succeeds", async () => {
    const fetchImpl = vi
      .fn()
      .mockResolvedValueOnce(new Response("upstream", { status: 503 }))
      .mockResolvedValueOnce(new Response(JSON.stringify(archive), { status: 200 }));
    await expect(fetchOpenMeteoJson("https://example.test/x", fetchImpl, 1000, 0)).resolves.toEqual(archive);
    expect(fetchImpl).toHaveBeenCalledTimes(2);
  });

  it("a body that fails to arrive after 200 headers is transient (retried, not permanent)", async () => {
    const aborted = () =>
      new Response(
        new ReadableStream({
          start(c) {
            c.error(new Error("terminated"));
          },
        }),
        { status: 200 },
      );
    const fetchImpl = vi.fn(async () => aborted());
    const err = await fetchOpenMeteoJson("https://example.test/x", fetchImpl, 1000, 0).catch((e: unknown) => e);
    expect(fetchImpl).toHaveBeenCalledTimes(2);
    expect((err as Error).message).toMatch(/^open-meteo body: /);
    expect(isTransientOpenMeteoError(err)).toBe(true);
  });

  it("a complete non-JSON body (proxy HTML page) is permanent, not transient", async () => {
    const fetchImpl = vi.fn(async () => new Response("<html>Bad gateway</html>", { status: 200 }));
    const err = await fetchOpenMeteoJson("https://example.test/x", fetchImpl, 1000, 0).catch((e: unknown) => e);
    expect(fetchImpl).toHaveBeenCalledTimes(1);
    expect((err as Error).message).toMatch(/^open-meteo: response is not JSON \(<html>Bad gateway/);
    expect(isTransientOpenMeteoError(err)).toBe(false);
  });

  it("retries a transport error once, then gives up with a plain message", async () => {
    const fetchImpl = vi.fn(async () => {
      throw Object.assign(new TypeError("fetch failed"), { cause: { code: "ECONNRESET" } });
    });
    const err = await fetchOpenMeteoJson("https://example.test/x", fetchImpl, 1000, 0).catch((e: unknown) => e);
    expect((err as Error).message).toBe("open-meteo transport: fetch failed (ECONNRESET)");
    expect(isTransientOpenMeteoError(err)).toBe(true);
    expect(fetchImpl).toHaveBeenCalledTimes(2);
  });
});
