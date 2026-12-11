"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { LoaderCircle, RefreshCw, TriangleAlert } from "lucide-react";
import styles from "./settings.module.css";
import { DisclosureRow, SelectValue, SettingRow, SettingsGroup } from "./controls";
import { ChatGPTAccess } from "./ChatGPTAccess";
import ChoiceControl from "@/components/coach-ds/ChoiceControl";
import type { AnthropicModelOption } from "@/lib/coach/anthropic-model-options";
import {
  HEALTH_TITLE,
  healthDetail,
  parseTurnFailure,
  providerHealth,
  type ProviderTurnFailure,
} from "@/lib/coach/provider-health";
import {
  accountRow,
  instructionsPreview,
  syncDetail,
  type SyncOutcome,
} from "@/lib/settings-format";
import {
  CHATGPT_MODEL_STATUS_COPY,
  INITIAL_CHATGPT_CATALOG,
  fetchChatGPTModelCatalog,
  showChatGPTProvider,
} from "@/components/coach/chatgpt-model-catalog";

/** The Whoop connector, read here only for when the last sync ran. */
type WhoopConnector = { last_sync_at: string | null };

type ByokState = { present: boolean; masked: string | null };
type AnthropicByokState = ByokState & {
  fallback_available: boolean;
  source: "user" | "env" | "none";
};
type ByokCheckStatus = "loading" | "ready" | "unavailable";
type CursorByokState = ByokState & { fallback_available: boolean };
type CursorModel = {
  id: string;
  display_name: string;
  description: string | null;
};
type ModelCatalogStatus =
  | "loading"
  | "ready"
  | "not_configured"
  | "invalid_key"
  | "unavailable";
type ByokError =
  | { kind: "invalid_key" }
  | { kind: "probe_failed" }
  | { kind: "request_failed"; message: string };

// Issue #587 — the Coach-model selection (a saved preference or the
// COACH_DEFAULT_MODEL override, both resolved server-side) is only known to
// GET /api/settings. COACH_DEFAULT_MODEL is server-only, so it can never be
// part of an initial client render: until that response lands, the picker
// renders an identical disabled placeholder on server and client — showing no
// model, and not interactively saveable — then adopts the effective selection.

const CURSOR_MODEL_STATUS_COPY: Record<ModelCatalogStatus, string> = {
  ready: "Choose any model enabled for your Cursor account.",
  loading: "Loading the models enabled for your Cursor account…",
  invalid_key: "Cursor rejected the current key. Update it below to load models.",
  unavailable: "Cursor model discovery is temporarily unavailable.",
  not_configured: "Add a Cursor key below to enable its model catalog.",
};

const ANTHROPIC_MODEL_STATUS_COPY: Record<ModelCatalogStatus, string> = {
  ready: "Choose any model available to your Anthropic account.",
  loading: "Loading the models available to your Anthropic account…",
  invalid_key: "Anthropic rejected the current key. Update it below to load models.",
  unavailable: "Anthropic model discovery is temporarily unavailable.",
  not_configured: "Add an Anthropic key below to enable its model catalog.",
};

/** The Settings anchors that open a row in place, such as the model menu's fix links. */
const OPENABLE = ["coach-instructions", "coach-byok", "coach-cursor-byok"] as const;
type Openable = (typeof OPENABLE)[number];

export default function SettingsPage() {
  const router = useRouter();
  const [systemPrompt, setSystemPrompt] = useState("");
  const [savedSystemPrompt, setSavedSystemPrompt] = useState("");
  // Mirrors savedSystemPrompt so loadSettings (a stable callback) can tell
  // whether the draft was edited since the last baseline without a stale closure.
  const savedSystemPromptRef = useRef("");
  // Bumped when an instructions save starts and again when it settles. A
  // settings load records it when issued and, if it changed by the time the
  // response lands, drops that response's instructions: the response may
  // predate the save and would put the older text (and baseline) back (#607).
  const promptSaveSeqRef = useRef(0);
  const [saving, setSaving] = useState(false);
  const [backgroundFailure, setBackgroundFailure] = useState<string | null>(null);
  const [promptError, setPromptError] = useState<string | null>(null);
  const [whoop, setWhoop] = useState<WhoopConnector | null>(null);
  const [syncing, setSyncing] = useState(false);
  const [syncOutcome, setSyncOutcome] = useState<SyncOutcome | null>(null);
  // Undefined until /api/settings answers; null when Apple shared no email.
  const [accountEmail, setAccountEmail] = useState<string | null | undefined>(undefined);
  const [byok, setByok] = useState<AnthropicByokState>({
    present: false,
    masked: null,
    fallback_available: false,
    source: "none",
  });
  const [byokStatus, setByokStatus] = useState<ByokCheckStatus>("loading");
  // Rows that open in place start closed, as the app's rows lead to pages;
  // a link to one (/settings#coach-byok) opens it.
  const [open, setOpen] = useState<Record<Openable, boolean>>({
    "coach-instructions": false,
    "coach-byok": false,
    "coach-cursor-byok": false,
  });
  const [byokInput, setByokInput] = useState("");
  const [byokSaving, setByokSaving] = useState(false);
  const [byokClearing, setByokClearing] = useState(false);
  const [byokError, setByokError] = useState<ByokError | null>(null);
  const [cursorByok, setCursorByok] = useState<CursorByokState>({
    present: false,
    masked: null,
    fallback_available: false,
  });
  const [cursorByokStatus, setCursorByokStatus] = useState<ByokCheckStatus>("loading");
  const [cursorByokInput, setCursorByokInput] = useState("");
  const [cursorByokSaving, setCursorByokSaving] = useState(false);
  const [cursorByokClearing, setCursorByokClearing] = useState(false);
  const [cursorByokError, setCursorByokError] = useState<ByokError | null>(
    null,
  );
  const [distanceUnit, setDistanceUnit] = useState<"" | "km" | "mi">("");
  const [distanceUnitSaving, setDistanceUnitSaving] = useState(false);
  // Bumped when a unit save starts and again when it settles; a settings load
  // that straddles a save drops its (possibly older) unit, like promptSaveSeqRef.
  const distanceSaveSeqRef = useRef(0);
  const [distanceUnitError, setDistanceUnitError] = useState<string | null>(null);
  const [modelPref, setModelPref] = useState("");
  // False until the effective selection (saved preference or the server-side
  // COACH_DEFAULT_MODEL default) arrives from GET /api/settings. While false
  // the picker stays disabled and shows no model, so an interim — possibly
  // overridden — selection can neither display wrong nor be saved.
  const [modelPrefLoaded, setModelPrefLoaded] = useState(false);
  // A failed settings load is explicit and retryable rather than an eternal
  // "Loading your saved model…" with no explanation or recovery path.
  const [modelPrefLoadFailed, setModelPrefLoadFailed] = useState(false);
  const [modelPrefReloading, setModelPrefReloading] = useState(false);
  const [anthropicModels, setAnthropicModels] = useState<AnthropicModelOption[]>([]);
  const [anthropicModelsStatus, setAnthropicModelsStatus] =
    useState<ModelCatalogStatus>("loading");
  const [cursorModels, setCursorModels] = useState<CursorModel[]>([]);
  const [cursorModelsStatus, setCursorModelsStatus] =
    useState<ModelCatalogStatus>("loading");
  // The latest Coach turn on each provider, when it failed for a reason the
  // person must fix (a rejected key, a plan out of usage).
  const [anthropicFailure, setAnthropicFailure] = useState<ProviderTurnFailure>(null);
  const [cursorFailure, setCursorFailure] = useState<ProviderTurnFailure>(null);
  const [chatGPTCatalog, setChatGPTCatalog] = useState(INITIAL_CHATGPT_CATALOG);
  const anthropicCatalogRequestRef = useRef(0);
  const cursorCatalogRequestRef = useRef(0);
  const [modelSaving, setModelSaving] = useState(false);
  const [modelError, setModelError] = useState<string | null>(null);

  const refreshWhoop = useCallback(() => {
    // Only for the Sync now row's "Last sync"; without it the row says "No sync yet".
    fetch("/api/connectors/whoop", { cache: "no-store" })
      .then((response) =>
        response.ok ? (response.json() as Promise<WhoopConnector>) : null,
      )
      .then((data) => setWhoop(data))
      .catch(() => setWhoop(null));
  }, []);

  const refreshCursorModels = useCallback(async () => {
    const request = ++cursorCatalogRequestRef.current;
    setCursorModelsStatus("loading");
    try {
      const response = await fetch("/api/me/cursor-models");
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const data = (await response.json()) as {
        status: Exclude<ModelCatalogStatus, "loading">;
        models: CursorModel[];
        recent_failure?: unknown;
      };
      if (request !== cursorCatalogRequestRef.current) return;
      setCursorModels(data.models);
      setCursorModelsStatus(data.status);
      setCursorFailure(parseTurnFailure(data.recent_failure));
    } catch {
      if (request !== cursorCatalogRequestRef.current) return;
      setCursorModels([]);
      setCursorModelsStatus("unavailable");
      setCursorFailure(null);
    }
  }, []);

  const refreshAnthropicModels = useCallback(async () => {
    const request = ++anthropicCatalogRequestRef.current;
    setAnthropicModelsStatus("loading");
    try {
      const response = await fetch("/api/me/anthropic-models");
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const data = await response.json() as {
        status: Exclude<ModelCatalogStatus, "loading">;
        models: AnthropicModelOption[];
        recent_failure?: unknown;
      };
      if (request !== anthropicCatalogRequestRef.current) return;
      setAnthropicModels(data.models);
      setAnthropicModelsStatus(data.status);
      setAnthropicFailure(parseTurnFailure(data.recent_failure));
    } catch {
      if (request !== anthropicCatalogRequestRef.current) return;
      setAnthropicModels([]);
      setAnthropicModelsStatus("unavailable");
      setAnthropicFailure(null);
    }
  }, []);

  // Load the effective Coach-model selection (saved preference or the
  // server-resolved COACH_DEFAULT_MODEL default) plus the raw instructions.
  // Failure is explicit and retryable (Retry control): the picker stays
  // fail-closed — disabled, selection unknown — while the payload is
  // unavailable, instead of loading forever or saving an unknown selection.
  const loadSettings = useCallback(async (): Promise<void> => {
    setModelPrefReloading(true);
    const promptSaveSeqAtIssue = promptSaveSeqRef.current;
    const distanceSaveSeqAtIssue = distanceSaveSeqRef.current;
    try {
      const response = await fetch("/api/settings");
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const data = (await response.json()) as {
        account_email?: string | null;
        system_prompt: string;
        model_pref?: string;
        cursor_available?: boolean;
        distance_unit?: string;
      };
      if (data === null || typeof data !== "object" || typeof data.model_pref !== "string") {
        throw new Error("malformed settings payload");
      }
      // A save that started or finished after this load was issued owns the
      // instructions and baseline; this response may predate it. The model
      // selection below is still adopted so the picker recovers.
      if (promptSaveSeqRef.current === promptSaveSeqAtIssue) {
        // Never clobber an edited draft (e.g. typed while the first load had
        // failed, then Retry): adopt the server text only when the draft still
        // equals the previous baseline. The baseline itself always refreshes,
        // so a kept draft correctly stays "Unsaved changes" against the new one.
        const previousBaseline = savedSystemPromptRef.current;
        setSystemPrompt((draft) =>
          draft === previousBaseline ? data.system_prompt : draft,
        );
        savedSystemPromptRef.current = data.system_prompt;
        setSavedSystemPrompt(data.system_prompt);
      }
      setModelPref(data.model_pref);
      setAccountEmail(typeof data.account_email === "string" ? data.account_email : null);
      // A unit save that started or finished after this load was issued owns
      // the picker; this response may predate it.
      if (distanceSaveSeqRef.current === distanceSaveSeqAtIssue) {
        setDistanceUnit(data.distance_unit === "mi" ? "mi" : "km");
      }
      setModelPrefLoaded(true);
      setModelPrefLoadFailed(false);
    } catch {
      setModelPrefLoadFailed(true);
    } finally {
      setModelPrefReloading(false);
    }
  }, []);

  useEffect(() => {
    refreshWhoop();
  }, [refreshWhoop]);

  // A link to a row that opens in place (the model menu's "Add key") opens it.
  useEffect(() => {
    function openFromHash() {
      const target = window.location.hash.slice(1);
      if ((OPENABLE as readonly string[]).includes(target)) {
        setOpen((previous) => ({ ...previous, [target]: true }));
        // The device groups above load after the page, so the browser's own
        // jump to the anchor lands short; go to the row once it is open.
        requestAnimationFrame(() => document.getElementById(target)?.scrollIntoView?.({ block: "start" }));
      }
    }
    // Deferred so this effect does not set state synchronously
    // (react-hooks/set-state-in-effect).
    queueMicrotask(openFromHash);
    window.addEventListener("hashchange", openFromHash);
    return () => window.removeEventListener("hashchange", openFromHash);
  }, []);

  useEffect(() => {
    fetch("/api/insights/status", { cache: "no-store" })
      .then((response) => response.ok ? response.json() : null)
      .then((status) => {
        const reasons = [status?.errorClass, status?.titleErrorClass];
        const reason = reasons.includes("bad_key") ? "bad_key" : reasons.includes("provider_error") ? "provider_error" : reasons.includes("no_key") ? "no_key" : null;
        if (reason === "bad_key") setBackgroundFailure("Anthropic rejected the current key. Update it below to restore insights and conversation titles.");
        else if (reason === "provider_error") setBackgroundFailure("Anthropic could not generate an insight or conversation title. Check your account credits and try again later.");
        else if (reason === "no_key") setBackgroundFailure("Add an Anthropic key below to enable insights and conversation titles.");
      })
      .catch(() => {});

    // Retryable; keeps the model picker fail-closed until this lands.
    queueMicrotask(() => { void loadSettings(); });

    fetch("/api/me/anthropic-key")
      .then((response) =>
        response.ok ? (response.json() as Promise<AnthropicByokState>) : null,
      )
      .then((data) => {
        if (!data) {
          setByokStatus("unavailable");
          return;
        }
        setByok(data);
        setByokStatus("ready");
      })
      .catch(() => setByokStatus("unavailable"));

    fetch("/api/me/cursor-key")
      .then((response) =>
        response.ok ? (response.json() as Promise<CursorByokState>) : null,
      )
      .then((data) => {
        if (!data) {
          setCursorByokStatus("unavailable");
          return;
        }
        setCursorByok(data);
        setCursorByokStatus("ready");
      })
      .catch(() => setCursorByokStatus("unavailable"));
    // Model discovery sets loading state immediately, so defer the initial
    // invocation (react-hooks/set-state-in-effect).
    queueMicrotask(() => {
      void refreshCursorModels();
      void refreshAnthropicModels();
    });
  }, [refreshCursorModels, refreshAnthropicModels, loadSettings]);

  const chatGPTCatalogController = useRef<AbortController | null>(null);
  const refreshChatGPTCatalog = useCallback(() => {
    chatGPTCatalogController.current?.abort();
    const controller = new AbortController();
    chatGPTCatalogController.current = controller;
    void fetchChatGPTModelCatalog(controller.signal).then((catalog) => {
      if (!controller.signal.aborted) setChatGPTCatalog(catalog);
    });
  }, []);

  useEffect(() => {
    refreshChatGPTCatalog();
    return () => chatGPTCatalogController.current?.abort();
  }, [refreshChatGPTCatalog]);

  // Connecting ChatGPT can select a ChatGPT model for someone with no other
  // working provider, so reload both the catalog and the saved model.
  const handleChatGPTChange = useCallback(() => {
    refreshChatGPTCatalog();
    void loadSettings();
  }, [refreshChatGPTCatalog, loadSettings]);

  function toggle(row: Openable) {
    setOpen((previous) => ({ ...previous, [row]: !previous[row] }));
  }

  async function syncNow() {
    if (syncing) return;
    setSyncing(true);
    try {
      const response = await fetch("/api/sync", { method: "POST" });
      const data = (await response.json().catch(() => null)) as {
        skipped?: boolean;
        lastSyncAt?: string;
        message?: string;
        recovery?: number;
        sleep?: number;
        workouts?: number;
      } | null;
      if (!response.ok || !data) {
        setSyncOutcome({ kind: "error" });
      } else if (data.message) {
        // An account with nothing for the server to pull says so.
        setSyncOutcome({ kind: "nothing", message: data.message });
      } else if (data.skipped) {
        setSyncOutcome({ kind: "skipped", at: data.lastSyncAt ? new Date(data.lastSyncAt) : new Date() });
      } else {
        const records = (data.recovery ?? 0) + (data.sleep ?? 0) + (data.workouts ?? 0);
        setSyncOutcome({ kind: "ok", records, at: new Date() });
      }
      refreshWhoop();
      router.refresh();
    } catch {
      setSyncOutcome({ kind: "error" });
    } finally {
      setSyncing(false);
    }
  }

  const trimmedByokInput = byokInput.trim();
  const byokShapeValid =
    trimmedByokInput.startsWith("sk-ant-") && trimmedByokInput.length >= 20;
  const trimmedCursorByokInput = cursorByokInput.trim();
  const cursorByokShapeValid =
    trimmedCursorByokInput.length >= 16 &&
    !/\s/.test(trimmedCursorByokInput);

  async function handleByokSave() {
    if (byokSaving || !byokShapeValid) return;
    setByokSaving(true);
    setByokError(null);
    try {
      const response = await fetch("/api/me/anthropic-key", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ key: trimmedByokInput }),
      });
      if (!response.ok) {
        setByokError({
          kind: "request_failed",
          message: `HTTP ${response.status}`,
        });
        return;
      }
      const data = (await response.json()) as
        | ({ ok: true } & AnthropicByokState)
        | {
            ok: false;
            code: "invalid_key" | "invalid_request" | "probe_failed";
      };
      if (data.ok === true) {
        setByok(data);
        setBackgroundFailure(null);
        setByokStatus("ready");
        setByokInput("");
        await refreshAnthropicModels();
        return;
      }
      if (data.code === "invalid_key") {
        setByokError({ kind: "invalid_key" });
      } else if (data.code === "probe_failed") {
        setByokError({ kind: "probe_failed" });
      } else {
        setByokError({ kind: "request_failed", message: data.code });
      }
    } catch (error) {
      setByokError({
        kind: "request_failed",
        message: error instanceof Error ? error.message : String(error),
      });
    } finally {
      setByokSaving(false);
    }
  }

  async function handleByokClear() {
    if (byokClearing) return;
    if (
      !confirm(
        byok.fallback_available
          ? "Remove your personal Anthropic key? Coach will use the shared server key."
          : "Remove your personal Anthropic key? Anthropic models will be unavailable until you add a key.",
      )
    ) {
      return;
    }
    setByokClearing(true);
    setByokError(null);
    try {
      const response = await fetch("/api/me/anthropic-key", {
        method: "DELETE",
      });
      if (!response.ok) {
        setByokError({
          kind: "request_failed",
          message: `HTTP ${response.status}`,
        });
        return;
      }
      const data = await response.json() as AnthropicByokState;
      setByok(data);
      setBackgroundFailure(null);
      setByokStatus("ready");
      setByokInput("");
      await refreshAnthropicModels();
    } catch (error) {
      setByokError({
        kind: "request_failed",
        message: error instanceof Error ? error.message : String(error),
      });
    } finally {
      setByokClearing(false);
    }
  }

  async function handleCursorByokSave() {
    if (cursorByokSaving || !cursorByokShapeValid) return;
    setCursorByokSaving(true);
    setCursorByokError(null);
    try {
      const response = await fetch("/api/me/cursor-key", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ key: trimmedCursorByokInput }),
      });
      if (!response.ok) {
        setCursorByokError({
          kind: "request_failed",
          message: `HTTP ${response.status}`,
        });
        return;
      }
      const data = (await response.json()) as
        | ({ ok: true } & CursorByokState)
        | {
            ok: false;
            code: "invalid_key" | "invalid_request" | "probe_failed";
          };
      if (data.ok === true) {
        setCursorByok(data);
        setCursorByokStatus("ready");
        setCursorByokInput("");
        await refreshCursorModels();
        return;
      }
      if (data.code === "invalid_key") {
        setCursorByokError({ kind: "invalid_key" });
      } else if (data.code === "probe_failed") {
        setCursorByokError({ kind: "probe_failed" });
      } else {
        setCursorByokError({
          kind: "request_failed",
          message: data.code,
        });
      }
    } catch (error) {
      setCursorByokError({
        kind: "request_failed",
        message: error instanceof Error ? error.message : String(error),
      });
    } finally {
      setCursorByokSaving(false);
    }
  }

  async function handleCursorByokClear() {
    if (cursorByokClearing) return;
    if (
      !confirm(
        "Remove your personal Cursor key? Coach will use the shared server key when available.",
      )
    ) {
      return;
    }
    setCursorByokClearing(true);
    setCursorByokError(null);
    try {
      const response = await fetch("/api/me/cursor-key", {
        method: "DELETE",
      });
      if (!response.ok) {
        setCursorByokError({
          kind: "request_failed",
          message: `HTTP ${response.status}`,
        });
        return;
      }
      const data = (await response.json()) as CursorByokState & {
        model_pref?: string;
      };
      setCursorByok(data);
      setCursorByokStatus("ready");
      setCursorByokInput("");
      if (data.model_pref) setModelPref(data.model_pref);
      // The Cursor-key route resolves the effective selection server-side
      // (parseModelPref), so it counts as a loaded selection even if the
      // settings request had not landed yet.
      setModelPrefLoaded(true);
      if (data.fallback_available) {
        await refreshCursorModels();
      } else {
        cursorCatalogRequestRef.current += 1;
        setCursorModels([]);
        setCursorModelsStatus("not_configured");
      }
    } catch (error) {
      setCursorByokError({
        kind: "request_failed",
        message: error instanceof Error ? error.message : String(error),
      });
    } finally {
      setCursorByokClearing(false);
    }
  }

  function byokErrorMessage(
    provider: "Anthropic" | "Cursor",
    error: ByokError,
  ): string {
    switch (error.kind) {
      case "invalid_key":
        return `That key was rejected by ${provider}. Double-check and try again.`;
      case "probe_failed":
        return `Couldn't reach ${provider} to verify the key. Try again in a moment.`;
      case "request_failed":
        return `Request failed: ${error.message}`;
    }
  }

  async function saveModelPref(next: string) {
    if (next === modelPref || modelSaving) return;
    if (!modelGroups.some((group) =>
      group.status === "ready" &&
      group.models.some((model) => `${group.prefix}:${model.id}` === next),
    )) return;
    const previous = modelPref;
    setModelPref(next);
    setModelSaving(true);
    setModelError(null);
    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ model_pref: next }),
      });
      if (!response.ok) {
        setModelPref(previous);
        const data = (await response.json().catch(() => null)) as
          | { error?: string }
          | null;
        setModelError(data?.error || `Couldn't save model (HTTP ${response.status}).`);
      } else {
        const data = (await response.json()) as { model_pref?: string };
        if (data.model_pref) setModelPref(data.model_pref);
        setModelPrefLoaded(true);
        // Coach seeds its picker from the cached route payload.
        router.refresh();
      }
    } catch (error) {
      setModelPref(previous);
      setModelError(
        error instanceof Error ? error.message : "Couldn't save model.",
      );
    } finally {
      setModelSaving(false);
    }
  }

  async function saveDistanceUnit(next: string) {
    if (next !== "km" && next !== "mi") return;
    if (next === distanceUnit || distanceUnitSaving) return;
    const previous = distanceUnit;
    distanceSaveSeqRef.current += 1;
    setDistanceUnit(next);
    setDistanceUnitSaving(true);
    setDistanceUnitError(null);
    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ distance_unit: next }),
      });
      if (!response.ok) {
        const data = (await response.json().catch(() => null)) as
          | { error?: string }
          | null;
        throw new Error(
          data?.error || `Couldn't save units (HTTP ${response.status}).`,
        );
      }
    } catch (error) {
      setDistanceUnit(previous);
      setDistanceUnitError(
        error instanceof Error ? error.message : "Couldn't save units.",
      );
    } finally {
      distanceSaveSeqRef.current += 1;
      setDistanceUnitSaving(false);
    }
  }

  async function saveSystemPrompt() {
    promptSaveSeqRef.current += 1;
    setSaving(true);
    setPromptError(null);
    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ system_prompt: systemPrompt }),
      });
      if (!response.ok) {
        const data = (await response.json().catch(() => null)) as
          | { error?: string }
          | null;
        throw new Error(
          data?.error || `Couldn't save instructions (HTTP ${response.status}).`,
        );
      }
      const data = (await response.json()) as { system_prompt: string };
      setSystemPrompt(data.system_prompt);
      savedSystemPromptRef.current = data.system_prompt;
      setSavedSystemPrompt(data.system_prompt);
    } catch (error) {
      setPromptError(
        error instanceof Error ? error.message : "Couldn't save instructions.",
      );
    } finally {
      promptSaveSeqRef.current += 1;
      setSaving(false);
    }
  }

  function handleLogoutSubmit(event: React.FormEvent<HTMLFormElement>) {
    if (!confirm("Sign out of Coach?\n\nYou’ll need to sign in with Apple again to use Coach.")) {
      event.preventDefault();
    }
  }

  const promptDirty = systemPrompt !== savedSystemPrompt;
  const showChatGPT = showChatGPTProvider(chatGPTCatalog.status, modelPref);
  const modelGroups = [
    {
      provider: "Anthropic",
      prefix: "anthropic",
      status: anthropicModelsStatus,
      models: anthropicModels,
    },
    {
      provider: "Cursor",
      prefix: "cursor",
      status: cursorModelsStatus,
      models: cursorModels,
    },
    ...(showChatGPT ? [{
      provider: "ChatGPT",
      prefix: "chatgpt",
      status: chatGPTCatalog.status,
      models: chatGPTCatalog.models,
    }] : []),
  ];
  const selectedModelMissing = !modelGroups.some((group) =>
    group.models.some((model) => `${group.prefix}:${model.id}` === modelPref),
  );
  const chatGPTStatusCopy = chatGPTCatalog.status === "ready" && modelPref.startsWith("chatgpt:") && !selectedModelMissing
    ? "Your selected model uses your ChatGPT plan limits."
    : CHATGPT_MODEL_STATUS_COPY[chatGPTCatalog.status];
  const modelDescription = modelError ??
    "Choose a model from a connected provider. Availability is checked with each provider.";

  // Each provider's row says where it stands in two words, as in the app;
  // the whole sentence, and the key, are in what the row opens.
  const anthropicHealth = providerHealth(anthropicModelsStatus, anthropicFailure);
  const cursorHealth = providerHealth(cursorModelsStatus, cursorFailure);
  const anthropicDetail = byokStatus === "loading" ? "Checking your key…"
    : byokStatus === "unavailable" ? "Couldn’t check your key"
    : byok.source === "user" ? (byok.masked ? `Your key ${byok.masked}` : "Your own key")
    : byok.source === "env" ? "Using the shared key"
    : anthropicHealth ? healthDetail(anthropicHealth, "Anthropic") : "Checking your key…";
  const cursorDetail = cursorByokStatus === "loading" ? "Checking your key…"
    : cursorByokStatus === "unavailable" ? "Couldn’t check your key"
    : cursorByok.present ? (cursorByok.masked ? `Your key ${cursorByok.masked}` : "Your own key")
    : cursorByok.fallback_available ? "Using the shared key"
    : cursorHealth ? healthDetail(cursorHealth, "Cursor") : "Checking your key…";
  // The Model row marks a model whose provider can't answer; the provider's
  // own row, below, says what is wrong.
  const modelProvider = modelPref.startsWith("anthropic:") ? "Anthropic"
    : modelPref.startsWith("cursor:") ? "Cursor" : null;
  const modelProviderHealth = modelProvider === "Anthropic" ? anthropicHealth
    : modelProvider === "Cursor" ? cursorHealth : null;
  const modelProblem = modelPrefLoaded && isBroken(modelProviderHealth) && modelProviderHealth
    ? `${modelProvider}: ${HEALTH_TITLE[modelProviderHealth]}`
    : null;
  const account = accountEmail === undefined ? null : accountRow(accountEmail);
  const syncFailed = syncOutcome?.kind === "error";
  const instructions = instructionsPreview(savedSystemPrompt);

  // ./layout.tsx puts this in the Settings column, after the device groups.
  return (
    <div className={styles.settingsSurface}>
      <SettingsGroup id="data" title="Data">
        <button
          type="button"
          className={styles.actionRow}
          onClick={() => void syncNow()}
          disabled={syncing}
          aria-label="Sync now"
          aria-describedby="sync-detail"
          data-track="settings:sync"
        >
          <span className={styles.rowCopy}>
            <span className={styles.rowName}>Sync now</span>
            <span className={styles.rowDetail} id="sync-detail">
              {syncDetail(syncOutcome, whoop?.last_sync_at ?? null)}
            </span>
          </span>
          {syncing ? (
            <span className={styles.rowValue}>Syncing…</span>
          ) : syncFailed ? (
            <span className={`${styles.rowValue} ${styles.rowValueDanger}`} role="status">
              <TriangleAlert size={14} strokeWidth={2.4} aria-hidden /> Couldn’t sync
            </span>
          ) : null}
          <span className={styles.rowAccessory} aria-hidden>
            {syncing ? (
              <LoaderCircle className={styles.spinner} size={17} strokeWidth={2.2} />
            ) : (
              <RefreshCw size={17} strokeWidth={2.2} />
            )}
          </span>
        </button>
      </SettingsGroup>

      <SettingsGroup id="preferences" title="Preferences">
        <SettingRow
          label="Distance"
          description={distanceUnitError
            ? <span className={styles.rowError} role="alert">{distanceUnitError}</span>
            : "Used by Coach and in Plans"}
        >
          <ChoiceControl
            name="Distance"
            options={[
              { value: "km", label: "Kilometers" },
              { value: "mi", label: "Miles" },
            ]}
            selected={distanceUnit === "" ? null : distanceUnit}
            busy={distanceUnitSaving || distanceUnit === ""}
            onSelect={(unit) => void saveDistanceUnit(unit)}
          />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup id="coach" title="Coach">
        <DisclosureRow
          id="coach-instructions"
          title="Instructions"
          detail={instructions ?? "Tell Coach about your goals and constraints"}
          // While open, the editor says it under the text.
          value={open["coach-instructions"] ? undefined
            : saving ? "Saving…" : promptError ? "Save failed" : promptDirty ? "Unsaved changes" : undefined}
          danger={Boolean(promptError)}
          open={open["coach-instructions"]}
          onToggle={() => toggle("coach-instructions")}
        >
          <p className={styles.panelNote}>
            Give Coach persistent context about how you want it to think and
            respond. This is added to Coach&rsquo;s built-in instructions, not a
            replacement for them. Leave it empty to use Coach as-is.
          </p>
          <textarea
            className={styles.promptInput}
            value={systemPrompt}
            onChange={(event) => setSystemPrompt(event.target.value)}
            aria-label="Coach instructions"
            placeholder="e.g. Keep answers to three sentences. Always mention my HRV trend."
            spellCheck={false}
          />
          <div className={styles.promptActions}>
            <span>
              <span aria-live="polite">
                {saving ? "Saving…" : promptError ? "Save failed" : promptDirty ? "Unsaved changes" : "Saved"}
              </span>
              {". Changes apply to your next message."}
            </span>
            <div className={styles.actionGroup}>
              <button
                type="button"
                className={styles.secondaryButton}
                onClick={() => setSystemPrompt("")}
                disabled={systemPrompt === ""}
              >
                Clear
              </button>
              <button
                type="button"
                className={styles.primaryButton}
                onClick={saveSystemPrompt}
                disabled={!promptDirty || saving}
              >
                {saving ? "Saving…" : "Save changes"}
              </button>
            </div>
          </div>
          {promptError && (
            <p className={styles.errorMessage} role="alert">
              {promptError}
            </p>
          )}
        </DisclosureRow>

        <div className={styles.rowBlock}>
          <SettingRow label="Model" description={modelDescription}>
            <span className={styles.modelValue}>
              {modelProblem ? (
                <TriangleAlert
                  className={styles.rowWarning}
                  size={15}
                  strokeWidth={2.4}
                  role="img"
                  aria-label={modelProblem}
                />
              ) : null}
              <SelectValue>
                <select
                  className={styles.select}
                  value={modelPrefLoaded ? modelPref : ""}
                  disabled={modelSaving || !modelPrefLoaded}
                  aria-label="Coach model"
                  aria-describedby={showChatGPT ? "chatgpt-model-status" : undefined}
                  onChange={(event) => saveModelPref(event.target.value)}
                >
                  {!modelPrefLoaded ? (
                    <option value="" disabled>
                      {modelPrefLoadFailed ? "Unavailable" : "Loading your saved model…"}
                    </option>
                  ) : null}
                  {modelGroups.map((group) => (
                    <optgroup
                      key={group.prefix}
                      label={group.provider}
                      disabled={group.status !== "ready"}
                    >
                      {group.models.map((model) => (
                        <option
                          key={model.id}
                          value={`${group.prefix}:${model.id}`}
                          disabled={group.status !== "ready"}
                        >
                          {model.display_name}
                        </option>
                      ))}
                      {group.models.length === 0 ? (
                        <option disabled value={`${group.prefix}:unavailable`}>
                          {group.status === "loading" ? "Loading models…" : "No models available"}
                        </option>
                      ) : null}
                    </optgroup>
                  ))}
                  {modelPrefLoaded && selectedModelMissing ? (
                    <option value={modelPref} disabled>
                      {modelPref.replace(/^chatgpt:/, "ChatGPT ").replace(/^(anthropic|cursor):/, "")} (saved, unavailable)
                    </option>
                  ) : null}
                </select>
              </SelectValue>
            </span>
          </SettingRow>
          {showChatGPT ? (
            <p id="chatgpt-model-status" className={styles.catalogStatus} role="status">
              {chatGPTStatusCopy}
            </p>
          ) : null}
          {modelPrefLoadFailed ? (
            <div className={styles.inlineControl} data-testid="model-load-error">
              <p className={styles.catalogStatus} role="alert">
                Couldn&apos;t load your saved model.
              </p>
              <button
                type="button"
                className={styles.secondaryButton}
                disabled={modelPrefReloading}
                onClick={() => { void loadSettings(); }}
              >
                Retry
              </button>
            </div>
          ) : null}
        </div>
      </SettingsGroup>

      <SettingsGroup
        id="provider-keys"
        title="Provider keys"
        note={backgroundFailure ? <p className={styles.groupNote} role="alert">{backgroundFailure}</p> : null}
      >
        <DisclosureRow
          id="coach-byok"
          title="Anthropic"
          detail={anthropicDetail}
          value={anthropicHealth ? HEALTH_TITLE[anthropicHealth] : undefined}
          danger={isBroken(anthropicHealth)}
          open={open["coach-byok"]}
          onToggle={() => toggle("coach-byok")}
        >
          <p className={styles.catalogStatus} role="status">{ANTHROPIC_MODEL_STATUS_COPY[anthropicModelsStatus]}</p>
          <p className={styles.panelNote}>
            {byokStatus === "loading" ? "Checking Anthropic access…"
              : byokStatus === "unavailable" ? "Couldn't check Anthropic key source. Reload Settings to try again."
              : byok.source === "user" ? "Anthropic requests use your encrypted personal API key."
              : byok.source === "env" ? "Anthropic requests use the shared server key."
              : "Add a personal API key to enable Anthropic models."}
          </p>

          {byok.present ? (
            <div className={styles.inlineControl}>
              <code className={styles.maskedKey}>{byok.masked}</code>
              <button
                type="button"
                className={styles.dangerButton}
                onClick={handleByokClear}
                disabled={byokClearing}
                data-track="settings:byok-clear"
              >
                {byokClearing ? "Removing…" : "Remove key"}
              </button>
            </div>
          ) : (
            <div className={styles.inlineControl}>
              <input
                className={styles.textInput}
                type="password"
                value={byokInput}
                onChange={(event) => {
                  setByokInput(event.target.value);
                  if (byokError) setByokError(null);
                }}
                placeholder="Paste sk-ant-…"
                aria-label="Personal Anthropic API key"
                autoComplete="off"
                spellCheck={false}
              />
              <button
                type="button"
                className={styles.primaryButton}
                onClick={handleByokSave}
                disabled={!byokShapeValid || byokSaving}
                data-track="settings:byok-save"
              >
                {byokSaving ? "Verifying…" : "Use this key"}
              </button>
            </div>
          )}

          {byokError && (
            <p className={styles.errorMessage} role="alert">
              {byokErrorMessage("Anthropic", byokError)}
            </p>
          )}
          <p className={styles.privacyNote}>
            Your key is encrypted at rest and never shown again after it is
            saved.
          </p>
        </DisclosureRow>

        <DisclosureRow
          id="coach-cursor-byok"
          title="Cursor"
          detail={cursorDetail}
          value={cursorHealth ? HEALTH_TITLE[cursorHealth] : undefined}
          danger={isBroken(cursorHealth)}
          open={open["coach-cursor-byok"]}
          onToggle={() => toggle("coach-cursor-byok")}
        >
          <p className={styles.catalogStatus} role="status">{CURSOR_MODEL_STATUS_COPY[cursorModelsStatus]}</p>
          <p className={styles.panelNote}>
            {cursorByokStatus === "loading" ? "Checking Cursor access…"
              : cursorByokStatus === "unavailable" ? "Couldn't check Cursor key source. Reload Settings to try again."
              : cursorByok.present
              ? "Cursor requests use your encrypted personal API key."
              : cursorByok.fallback_available
                ? "Cursor requests use the shared server key."
                : "Add a personal API key to enable Cursor models."}
          </p>

          {cursorByok.present ? (
            <div className={styles.inlineControl}>
              <code className={styles.maskedKey}>{cursorByok.masked}</code>
              <button
                type="button"
                className={styles.dangerButton}
                onClick={handleCursorByokClear}
                disabled={cursorByokClearing}
                data-track="settings:cursor-byok-clear"
              >
                {cursorByokClearing ? "Removing…" : "Remove key"}
              </button>
            </div>
          ) : (
            <div className={styles.inlineControl}>
              <input
                className={styles.textInput}
                type="password"
                value={cursorByokInput}
                onChange={(event) => {
                  setCursorByokInput(event.target.value);
                  if (cursorByokError) setCursorByokError(null);
                }}
                placeholder="Paste Cursor API key"
                aria-label="Personal Cursor API key"
                autoComplete="off"
                spellCheck={false}
              />
              <button
                type="button"
                className={styles.primaryButton}
                onClick={handleCursorByokSave}
                disabled={!cursorByokShapeValid || cursorByokSaving}
                data-track="settings:cursor-byok-save"
              >
                {cursorByokSaving ? "Verifying…" : "Use this key"}
              </button>
            </div>
          )}

          {cursorByokError && (
            <p className={styles.errorMessage} role="alert">
              {byokErrorMessage("Cursor", cursorByokError)}
            </p>
          )}
          <p className={styles.privacyNote}>
            Your key is verified without a model turn, then encrypted at
            rest.
          </p>
        </DisclosureRow>

        <ChatGPTAccess onChange={handleChatGPTChange} />
      </SettingsGroup>

      <SettingsGroup id="account" title="Account">
        {account ? (
          <div className={styles.rowBlock} data-testid="settings-account">
            <SettingRow label={account.title} description={account.detail ?? undefined} />
          </div>
        ) : null}
        <form
          method="post"
          action="/api/auth/logout"
          onSubmit={handleLogoutSubmit}
          className={styles.signoutForm}
        >
          <button
            type="submit"
            className={styles.signoutRow}
            data-track="auth:signout"
          >
            Sign out
          </button>
        </form>
      </SettingsGroup>
    </div>
  );
}

/** A provider that can't answer until the person acts: its state is said in the danger color. */
function isBroken(health: ReturnType<typeof providerHealth>): boolean {
  return health === "keyRejected" || health === "outOfUsage" || health === "reauthorizationRequired";
}
