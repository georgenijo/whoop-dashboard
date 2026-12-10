"use client";

import { useCallback, useEffect, useState } from "react";
import { Watch } from "lucide-react";
import styles from "./settings.module.css";
import type { ConnectedDevice, ConnectedDevices } from "@/lib/db/connected-devices";
import type { DeviceId } from "@/lib/devices";

// Settings -> Devices, rendered by ./layout.tsx only when MULTI_DEVICE=1.
// One MAIN device supplies sleep, recovery, HRV, resting HR and strain; every
// other connected device only adds workouts. The list is read from
// GET /api/me/devices and the main device is switched with PUT. Oura is
// intentionally not listed: it is not built yet.

const SHOWN: readonly DeviceId[] = ["whoop", "apple_health", "garmin"];

const PUT_ERRORS: Record<string, string> = {
  not_connected: "Connect that device before making it your main device.",
  not_main_capable: "That device can't be the main device.",
  invalid_device: "That device isn't recognised.",
};

function formatDay(date: string | null): string | null {
  if (!date) return null;
  const parsed = new Date(`${date}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime())) return date;
  return parsed.toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
    timeZone: "UTC",
  });
}

function statusLine(device: ConnectedDevice): string {
  if (!device.connected) {
    return device.id === "apple_health"
      ? "Not connected. Connect it from the Coach app on your iPhone."
      : "Not connected.";
  }
  const day = formatDay(device.last_data_date);
  return day ? `Last data ${day}` : "Connected. No data yet.";
}

export default function DevicesCard({
  garminEnabled,
  isAdmin = false,
}: {
  garminEnabled: boolean;
  /** Set by ./layout.tsx from ADMIN_APPLE_SUB; offers "Preview setup". */
  isAdmin?: boolean;
}) {
  const [state, setState] = useState<ConnectedDevices | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const refresh = useCallback(() => {
    fetch("/api/me/devices", { cache: "no-store" })
      .then((r) => (r.ok ? (r.json() as Promise<ConnectedDevices>) : null))
      .then((data) => {
        setState(data);
        setLoadError(!data);
      })
      .catch(() => {
        setState(null);
        setLoadError(true);
      });
  }, []);

  useEffect(() => {
    refresh();
  }, [refresh]);

  async function chooseMain(id: DeviceId) {
    if (saving || state?.main_device === id) return;
    setSaving(true);
    setError(null);
    try {
      const res = await fetch("/api/me/devices", {
        method: "PUT",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ main_device: id }),
      });
      const data = (await res.json().catch(() => null)) as
        | (Partial<ConnectedDevices> & { error?: string })
        | null;
      if (!res.ok) {
        setError(PUT_ERRORS[data?.error ?? ""] ?? "Couldn't change your main device. Try again.");
      } else if (data?.devices) {
        setState(data as ConnectedDevices);
      } else {
        refresh();
      }
    } catch {
      setError("Couldn't reach the server.");
    } finally {
      setSaving(false);
    }
  }

  const devices = SHOWN.map((id) => state?.devices.find((d) => d.id === id)).filter(
    (d): d is ConnectedDevice => d !== undefined,
  );
  const mainChoices = devices.filter((d) => d.can_be_main && d.connected);

  return (
    <section className={styles.settingsSection} aria-labelledby="devices-heading" id="devices">
      <div className={styles.sectionIntro}>
        <span className={styles.sectionIcon}>
          <Watch aria-hidden size={18} />
        </span>
        <div>
          <h2 id="devices-heading">Devices</h2>
          <p>
            Your main device supplies your sleep, recovery, HRV, resting heart rate and strain. Every other
            device you connect adds workouts.
          </p>
        </div>
      </div>

      <div className={styles.sectionBody}>
        {loadError ? (
          <div className={styles.connectorRow}>
            <p className={styles.connectorMeta}>Couldn&apos;t load your devices.</p>
            <div className={styles.actionGroup}>
              <button type="button" className={styles.secondaryButton} onClick={refresh}>
                Retry
              </button>
            </div>
          </div>
        ) : !state ? (
          <p className={styles.connectorMeta}>Checking devices…</p>
        ) : (
          <>
            {devices.map((device) => (
              <div className={styles.connectorRow} key={device.id} data-testid={`device-${device.id}`}>
                <div className={styles.connectorIdentity}>
                  <div>
                    <div className={styles.connectorTitle}>
                      <h3>{device.label}</h3>
                      <span
                        className={`${styles.status} ${device.connected ? styles.statusGood : styles.statusMuted}`}
                      >
                        <span className={styles.statusDot} aria-hidden />
                        {device.connected ? "Connected" : "Not connected"}
                      </span>
                      {device.is_main ? <span className={styles.sourceBadge}>Main device</span> : null}
                    </div>
                    <p className={styles.connectorMeta}>{statusLine(device)}</p>
                    {device.id === "garmin" ? (
                      <p className={styles.connectorMeta}>
                        Adds runs and VO2 max. Make it your main device if it is the watch you wear all day: it
                        then supplies sleep, HRV and resting heart rate too.
                      </p>
                    ) : null}
                  </div>
                </div>
                <div className={styles.actionGroup}>
                  {device.id === "whoop" && !device.connected ? (
                    <button
                      type="button"
                      className={styles.primaryButton}
                      onClick={() => {
                        window.location.href = "/api/auth/login";
                      }}
                      data-track="devices:connect-whoop"
                    >
                      Connect Whoop
                    </button>
                  ) : null}
                  {device.id === "garmin" && garminEnabled ? (
                    <a
                      href="#garmin-heading"
                      className={device.connected ? styles.secondaryButton : styles.primaryButton}
                      data-track="devices:garmin-key"
                    >
                      {device.connected ? "Manage key" : "Enter API key"}
                    </a>
                  ) : null}
                </div>
              </div>
            ))}

            <div className={styles.divider} />

            <div role="radiogroup" aria-label="Main device" className={styles.stackedSetting}>
              <div className={styles.settingCopy}>
                <h3>Main device</h3>
                <p>
                  {state.main_device
                    ? "Switch which connected device supplies your daily metrics."
                    : "Choose a connected device to supply your daily metrics."}
                </p>
              </div>
              {mainChoices.length === 0 ? (
                <p className={styles.connectorMeta}>
                  Connect Whoop or Garmin here, or Apple Health from the iPhone app, to pick a main device.
                </p>
              ) : (
                <div className={styles.actionGroup}>
                  {mainChoices.map((d) => {
                    const selected = state.main_device === d.id;
                    return (
                      <button
                        key={d.id}
                        type="button"
                        role="radio"
                        aria-checked={selected}
                        disabled={saving}
                        className={selected ? styles.primaryButton : styles.secondaryButton}
                        onClick={() => void chooseMain(d.id)}
                        data-track={`devices:main-${d.id}`}
                      >
                        {d.label}
                      </button>
                    );
                  })}
                </div>
              )}
              {mainChoices.length === 1 && state.main_device === mainChoices[0].id ? (
                <p className={styles.connectorMeta}>
                  Connect a second device that can be main (Whoop, Garmin or Apple Health) to switch.
                </p>
              ) : null}
              {error ? (
                <p className={styles.errorMessage} role="alert">
                  {error}
                </p>
              ) : null}
            </div>
          </>
        )}

        {isAdmin ? (
          <div className={styles.connectorRow} data-testid="preview-setup">
            <div className={styles.connectorIdentity}>
              <div>
                <div className={styles.connectorTitle}>
                  <h3>Preview setup</h3>
                </div>
                <p className={styles.connectorMeta}>
                  See the first-time device choice as a new person does. Nothing is saved.
                </p>
              </div>
            </div>
            <div className={styles.actionGroup}>
              {/* Leaves the dashboard root layout for the onboarding one, which needs a full load. */}
              <a href="/welcome?preview=1" className={styles.secondaryButton} data-track="devices:preview-setup">
                Preview setup
              </a>
            </div>
          </div>
        ) : null}
      </div>
    </section>
  );
}
