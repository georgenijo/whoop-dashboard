"use client";

import { useCallback, useEffect, useState } from "react";
import ChoiceControl from "@/components/coach-ds/ChoiceControl";
import styles from "./settings.module.css";
import { SettingsGroup } from "./controls";
import type { ConnectedDevice, ConnectedDevices } from "@/lib/db/connected-devices";
import type { DeviceId } from "@/lib/devices";
import { relativeAgo } from "@/lib/settings-format";

// Settings -> Devices, the first group, rendered by ./layout.tsx: one row per
// device, as in the app (`SettingsContent.devicesGroup` in
// apps/ios/Sources/SettingsView.swift). A row's value says where the device
// stands ("Main", "Connected", "Reconnect needed"); a device that isn't
// connected offers its verb instead ("Connect", "Add key"). One MAIN device
// supplies sleep, recovery, HRV, resting HR and strain; every other connected
// device only adds workouts. The list is read from GET /api/me/devices and
// the main device is switched with PUT. Oura is not listed: it is not built.

const SHOWN: readonly DeviceId[] = ["whoop", "apple_health", "garmin"];

const PUT_ERRORS: Record<string, string> = {
  not_connected: "Connect that device before making it your main device.",
  not_main_capable: "That device can't be the main device.",
  invalid_device: "That device isn't recognised.",
};

type WhoopStatus = "connected" | "needs_reconnect" | "disconnected";
type WhoopConnector = { status: WhoopStatus; last_event_at: string | null };

function readWhoop(data: unknown): WhoopConnector | null {
  const status = (data as { status?: unknown } | null)?.status;
  if (status !== "connected" && status !== "needs_reconnect" && status !== "disconnected") return null;
  const lastEvent = (data as { last_event_at?: unknown }).last_event_at;
  return { status, last_event_at: typeof lastEvent === "string" ? lastEvent : null };
}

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

function lastData(device: ConnectedDevice): string {
  const day = formatDay(device.last_data_date);
  return day ? `Last data ${day}` : "No data yet";
}

/** Whether Settings offers the choice of main device: none chosen yet, or two that could be it. */
function canChooseMain(choices: ConnectedDevice[], main: DeviceId | null): boolean {
  return choices.length >= 2 || (main === null && choices.length > 0);
}

export default function DevicesCard({
  isAdmin = false,
}: {
  /** Set by ./layout.tsx from ADMIN_APPLE_SUB; offers "Preview setup". */
  isAdmin?: boolean;
}) {
  const [state, setState] = useState<ConnectedDevices | null>(null);
  const [whoop, setWhoop] = useState<WhoopConnector | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [saving, setSaving] = useState(false);
  const [disconnecting, setDisconnecting] = useState(false);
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
    // The device list says whether Whoop is connected; only the connector
    // knows that its sign-in lapsed. Without it the row still works.
    fetch("/api/connectors/whoop", { cache: "no-store" })
      .then((r) => (r.ok ? r.json() : null))
      .then((data) => setWhoop(readWhoop(data)))
      .catch(() => setWhoop(null));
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

  async function disconnectWhoop() {
    if (disconnecting) return;
    if (!confirm("Disconnect Whoop?\n\nNew Whoop data will stop syncing. Your saved history stays in Coach.")) return;
    setDisconnecting(true);
    setError(null);
    try {
      const res = await fetch("/api/auth/whoop/disconnect", { method: "POST" });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      refresh();
    } catch {
      setError("Couldn't disconnect Whoop. Try again.");
    } finally {
      setDisconnecting(false);
    }
  }

  function connectWhoop() {
    window.location.href = "/api/auth/login";
  }

  const devices = SHOWN.map((id) => state?.devices.find((d) => d.id === id)).filter(
    (d): d is ConnectedDevice => d !== undefined,
  );
  const mainChoices = devices.filter((d) => d.can_be_main && d.connected);

  function value(device: ConnectedDevice) {
    if (device.id === "whoop" && whoop?.status === "needs_reconnect") {
      return <span className={`${styles.rowValue} ${styles.rowValueDanger}`}>Reconnect needed</span>;
    }
    if (!device.connected) {
      return device.id === "apple_health" ? <span className={styles.rowValue}>Not connected</span> : null;
    }
    return <span className={styles.rowValue}>{device.is_main ? "Main" : "Connected"}</span>;
  }

  function detail(device: ConnectedDevice): React.ReactNode {
    if (device.id === "apple_health" && !device.connected) return "Connect it from the Coach app on your iPhone";
    if (device.id === "garmin" && !device.connected) return "Uses your Garmin personal API key";
    if (!device.connected) return "Recovery, sleep, strain and workouts";
    if (device.id === "whoop" && whoop?.last_event_at) {
      return (
        <>
          {lastData(device)}
          <br />
          Latest Whoop update {relativeAgo(whoop.last_event_at)}, individual metrics may differ
        </>
      );
    }
    return lastData(device);
  }

  function action(device: ConnectedDevice) {
    if (device.id === "whoop") {
      if (whoop?.status === "needs_reconnect") {
        return (
          <button type="button" className={styles.primaryButton} onClick={connectWhoop} data-track="whoop:reconnect">
            Reconnect
          </button>
        );
      }
      if (!device.connected && whoop?.status !== "connected") {
        return (
          <button
            type="button"
            className={styles.primaryButton}
            aria-label="Connect Whoop"
            onClick={connectWhoop}
            data-track="devices:connect-whoop"
          >
            Connect
          </button>
        );
      }
      if (whoop?.status === "connected") {
        return (
          <button
            type="button"
            className={styles.dangerButton}
            onClick={() => void disconnectWhoop()}
            disabled={disconnecting}
            data-track="whoop:disconnect"
          >
            {disconnecting ? "Disconnecting…" : "Disconnect"}
          </button>
        );
      }
      return null;
    }
    if (device.id === "garmin") {
      return (
        <a
          href="#garmin-heading"
          className={device.connected ? styles.secondaryButton : styles.primaryButton}
          data-track="devices:garmin-key"
        >
          {device.connected ? "Manage key" : "Add key"}
        </a>
      );
    }
    return null;
  }

  return (
    <SettingsGroup
      id="devices"
      title="Devices"
      note={error ? (
        <p className={styles.groupNote} role="alert">
          {error}
        </p>
      ) : null}
    >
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
        <div className={styles.connectorRow}>
          <p className={styles.connectorMeta}>Checking devices…</p>
        </div>
      ) : (
        <>
          {devices.map((device) => (
            <div className={`${styles.connectorRow} ${styles.deviceRow}`} key={device.id} data-testid={`device-${device.id}`}>
              <div className={styles.connectorIdentity}>
                <h3 className={styles.rowTitle}>{device.label}</h3>
                <p className={styles.connectorMeta}>{detail(device)}</p>
              </div>
              <div className={styles.actionGroup}>
                {value(device)}
                {action(device)}
              </div>
            </div>
          ))}

          {canChooseMain(mainChoices, state.main_device) ? (
            <div className={styles.settingRow}>
              <div className={styles.settingCopy}>
                <h3>Main device</h3>
                <p>Supplies sleep, recovery and strain</p>
              </div>
              <ChoiceControl
                name="Main device"
                options={mainChoices.map((d) => ({ value: d.id, label: d.label }))}
                selected={state.main_device}
                busy={saving}
                onSelect={(id) => void chooseMain(id)}
              />
            </div>
          ) : null}
        </>
      )}

      {isAdmin ? (
        <div className={styles.connectorRow} data-testid="preview-setup">
          <div className={styles.connectorIdentity}>
            <h3 className={styles.rowTitle}>Preview setup</h3>
            <p className={styles.connectorMeta}>
              See the first-time device choice as a new person does. Nothing is saved.
            </p>
          </div>
          <div className={styles.actionGroup}>
            {/* Leaves the dashboard root layout for the onboarding one, which needs a full load. */}
            <a href="/welcome?preview=1" className={styles.secondaryButton} data-track="devices:preview-setup">
              Preview setup
            </a>
          </div>
        </div>
      ) : null}
    </SettingsGroup>
  );
}
