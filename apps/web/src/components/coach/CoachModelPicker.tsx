"use client";

import {
  Check,
  ChevronDown,
  ChevronRight,
  KeyRound,
  LoaderCircle,
  Search,
  TriangleAlert,
  WifiOff,
} from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import {
  useCallback,
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent,
  type ReactNode,
} from "react";
import type { CoachEffort } from "@/lib/coach/provider";
import {
  cursorBooleanParameterValues,
  cursorModelParametersFor,
  cursorReasoningValueLabel,
  isCursorReasoningParameter,
  type CursorModelOption,
  type CursorModelParameterDefinition,
  type CursorModelParamsByModel,
} from "@/lib/coach/cursor-model-params";
import {
  effectiveAnthropicEffort,
  type AnthropicModelOption,
} from "@/lib/coach/anthropic-model-options";
import { contextWindowFor } from "@/lib/coach/context-window";
import {
  modelLogo,
  splitModelFamilies,
  type ModelLogoKind,
  type ModelProviderName,
} from "@/lib/coach/model-logo";
import {
  HEALTH_TITLE,
  chatGPTHealth,
  healthAction,
  healthDetail,
  healthIsProblem,
  parseTurnFailure,
  providerHealth,
  type CatalogStatus,
  type ProviderHealth,
  type ProviderTurnFailure,
} from "@/lib/coach/provider-health";
import CoachContextMeter from "@/components/coach/CoachContextMeter";
import ModelLogo from "@/components/coach/ModelLogo";
import type { ThreadContext } from "@/components/coach/useChatSend";
import {
  INITIAL_CHATGPT_CATALOG,
  fetchChatGPTModelCatalog,
  showChatGPTProvider,
} from "./chatgpt-model-catalog";

type Provider = ModelProviderName;

type ModelOption = {
  value: string;
  label: string;
  provider: Provider;
  cursorModel?: CursorModelOption;
  anthropicModel?: AnthropicModelOption;
  available: boolean;
  logo: ModelLogoKind | null;
};

type Props = {
  initialModelPref: string;
  modelPref?: string;
  onModelPrefChange?: (modelPref: string) => void;
  initialCoachEffort: CoachEffort;
  initialCursorModelParams?: CursorModelParamsByModel;
  disabled: boolean;
  onSavingChange: (saving: boolean) => void;
  /** Open thread's context figure (issue #608); null hides the meter. */
  context?: ThreadContext | null;
};

const PROVIDERS: readonly Provider[] = ["Anthropic", "Cursor", "ChatGPT"];

/** A catalog this long gets a search field, as in the app. */
export const MODEL_SEARCH_THRESHOLD = 12;

/** Up to this many reasoning levels are segments; more are one pop-up. */
const SEGMENT_LIMIT = 5;

const EFFORT_ORDER: readonly CoachEffort[] = ["off", "low", "medium", "high", "xhigh", "max"];

const EFFORTS: Record<CoachEffort, { label: string; detail: string }> = {
  off: { label: "None", detail: "No extended reasoning" },
  low: { label: "Low", detail: "Fastest" },
  medium: { label: "Medium", detail: "Balanced" },
  high: { label: "High", detail: "Thorough" },
  xhigh: { label: "Extra high", detail: "More thorough" },
  max: { label: "Max", detail: "Deepest" },
};

const SETTINGS_HREF: Record<Provider, string> = {
  Anthropic: "/settings#coach-byok",
  Cursor: "/settings#coach-cursor-byok",
  ChatGPT: "/settings#coach-chatgpt",
};

/** What a Cursor reasoning value means (`CursorReasoningWording`). */
export function cursorReasoningDetail(value: string): string {
  switch (value.toLowerCase()) {
    case "none":
    case "false":
    case "off": return "No extended reasoning";
    case "low": return "Fastest";
    case "medium": return "Balanced";
    case "high": return "Thorough";
    case "true":
    case "on": return "Reasons before answering";
    default: return "Deepest";
  }
}

/** The one line under the reasoning control: what the level means, and the model it applies to. */
export function reasoningCaption(model: string, note: string | null): string {
  return note ? `${note}. Applies to ${model}.` : `Applies to ${model}.`;
}

/** The part of a saved preference after its provider. */
function modelId(value: string): string {
  return value.slice(value.indexOf(":") + 1);
}

/**
 * Choosing Coach's model, from the composer, as the app's model sheet does.
 *
 * The button is the model's maker's mark (its name when it has none) with a
 * badge when its provider can't answer. The menu is one segmented control of
 * providers over a flat list of the chosen provider's models, the newest of
 * each family first and older versions folded away. A provider that can't
 * answer carries a mark on its segment and says why under the control, with
 * its fix as a link. Searching swaps the control for one list of every match.
 * Reasoning is always about the chosen model, under the list; "Check providers
 * again" is the menu's foot.
 */
export default function CoachModelPicker({
  initialModelPref,
  modelPref: controlledModelPref,
  onModelPrefChange,
  initialCoachEffort,
  initialCursorModelParams = {},
  disabled,
  onSavingChange,
  context = null,
}: Props) {
  const router = useRouter();
  const menuId = useId();
  const controlRef = useRef<HTMLDivElement>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const [localModelPref, setLocalModelPref] = useState(initialModelPref);
  const modelPref = controlledModelPref ?? localModelPref;
  const setModelPref = onModelPrefChange ?? setLocalModelPref;
  const [coachEffort, setCoachEffort] = useState(initialCoachEffort);
  const [cursorModelParams, setCursorModelParams] = useState(initialCursorModelParams);
  const [cursorModels, setCursorModels] = useState<CursorModelOption[]>([]);
  const [catalogStatus, setCatalogStatus] = useState<CatalogStatus>("loading");
  const [cursorFailure, setCursorFailure] = useState<ProviderTurnFailure>(null);
  const [anthropicModels, setAnthropicModels] = useState<AnthropicModelOption[]>([]);
  const [anthropicStatus, setAnthropicStatus] = useState<CatalogStatus>("loading");
  const [anthropicFailure, setAnthropicFailure] = useState<ProviderTurnFailure>(null);
  const [chatGPTCatalog, setChatGPTCatalog] = useState(INITIAL_CHATGPT_CATALOG);
  const catalogControllerRef = useRef<AbortController | null>(null);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState("");
  /** The provider whose models are listed; null follows the chosen model's. */
  const [lens, setLens] = useState<Provider | null>(null);
  const [showsOlder, setShowsOlder] = useState<ReadonlySet<Provider>>(() => new Set());

  const refreshCatalogs = useCallback(() => {
    catalogControllerRef.current?.abort();
    const controller = new AbortController();
    catalogControllerRef.current = controller;
    setCatalogStatus("loading");
    setAnthropicStatus("loading");

    async function load(provider: "anthropic" | "cursor") {
      try {
        const response = await fetch(`/api/me/${provider}-models`, { signal: controller.signal });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const data = await response.json() as {
          status: Exclude<CatalogStatus, "loading">;
          models: AnthropicModelOption[] | CursorModelOption[];
          recent_failure?: unknown;
        };
        if (controller.signal.aborted) return;
        const failure = parseTurnFailure(data.recent_failure);
        if (provider === "anthropic") {
          setAnthropicModels(data.models as AnthropicModelOption[]);
          setAnthropicStatus(data.status);
          setAnthropicFailure(failure);
        } else {
          setCursorModels(data.models as CursorModelOption[]);
          setCatalogStatus(data.status);
          setCursorFailure(failure);
        }
      } catch {
        if (controller.signal.aborted) return;
        if (provider === "anthropic") {
          setAnthropicModels([]);
          setAnthropicStatus("unavailable");
        } else {
          setCursorModels([]);
          setCatalogStatus("unavailable");
        }
      }
    }
    void load("anthropic");
    void load("cursor");
    void fetchChatGPTModelCatalog(controller.signal).then((catalog) => {
      if (!controller.signal.aborted) setChatGPTCatalog(catalog);
    });
  }, []);

  useEffect(() => {
    let active = true;
    queueMicrotask(() => {
      if (active && (!catalogControllerRef.current || catalogControllerRef.current.signal.aborted)) {
        refreshCatalogs();
      }
    });
    return () => {
      active = false;
      catalogControllerRef.current?.abort();
    };
  }, [refreshCatalogs]);

  const options = useMemo<ModelOption[]>(() => {
    const option = (value: string, label: string, provider: Provider, extra: Partial<ModelOption>, available: boolean): ModelOption => ({
      value,
      label,
      provider,
      available,
      logo: modelLogo({ label, id: modelId(value), provider }),
      ...extra,
    });
    const discovered: ModelOption[] = [
      ...anthropicModels.map((model) =>
        option(`anthropic:${model.id}`, model.display_name, "Anthropic", { anthropicModel: model }, anthropicStatus === "ready")),
      ...cursorModels.map((model) =>
        option(`cursor:${model.id}`, model.display_name, "Cursor", { cursorModel: model }, catalogStatus === "ready")),
      ...chatGPTCatalog.models.map((model) =>
        option(`chatgpt:${model.id}`, model.display_name, "ChatGPT", {}, chatGPTCatalog.status === "ready")),
    ];
    if (!discovered.some((candidate) => candidate.value === modelPref)) {
      const provider: Provider = modelPref.startsWith("chatgpt:") ? "ChatGPT"
        : modelPref.startsWith("cursor:") ? "Cursor" : "Anthropic";
      discovered.push(option(modelPref, modelPref.replace(/^(anthropic|cursor|chatgpt):/, ""), provider, {}, false));
    }
    return discovered;
  }, [anthropicModels, anthropicStatus, cursorModels, catalogStatus, chatGPTCatalog, modelPref]);

  const selectedOption = options.find((option) => option.value === modelPref)!;
  const showChatGPT = showChatGPTProvider(chatGPTCatalog.status, modelPref);
  const providers = useMemo(
    () => PROVIDERS.filter((provider) => provider !== "ChatGPT" || showChatGPT),
    [showChatGPT],
  );
  const health: Record<Provider, ProviderHealth | null> = {
    Anthropic: providerHealth(anthropicStatus, anthropicFailure),
    Cursor: providerHealth(catalogStatus, cursorFailure),
    ChatGPT: chatGPTHealth(chatGPTCatalog.status),
  };
  /** Models each provider's catalog lists, without a saved model it no longer does. */
  const listedCount: Record<Provider, number> = {
    Anthropic: anthropicModels.length,
    Cursor: cursorModels.length,
    ChatGPT: chatGPTCatalog.models.length,
  };
  const lensProvider = lens && providers.includes(lens) ? lens : selectedOption.provider;
  const selectedHealth = health[selectedOption.provider];
  const problem = healthIsProblem(selectedHealth) ? selectedHealth : null;
  const loadingCatalogs = anthropicStatus === "loading" || catalogStatus === "loading" ||
    chatGPTCatalog.status === "loading";
  const status = saving ? "Saving…" : loadingCatalogs ? "Checking providers…" : null;
  const needsRecheck = providers.some((provider) => health[provider] !== null && health[provider] !== "ready");

  const searchable = options.length > MODEL_SEARCH_THRESHOLD;
  const trimmedQuery = query.trim();
  const searching = searchable && trimmedQuery !== "";
  const results = useMemo(() => {
    if (!searching) return [];
    const needle = trimmedQuery.toLowerCase();
    const matches = options.filter((option) =>
      option.label.toLowerCase().includes(needle) || modelId(option.value).toLowerCase().includes(needle));
    return providers.flatMap((provider) => matches.filter((option) => option.provider === provider));
  }, [options, providers, searching, trimmedQuery]);

  const selectedChatGPT = selectedOption.provider === "ChatGPT";
  const chatGPTTriggerDetail = selectedChatGPT
    ? !selectedOption.available && chatGPTCatalog.status !== "loading" ? "ChatGPT unavailable" : "ChatGPT plan"
    : null;
  const selectedAnthropicEffort = selectedOption.anthropicModel
    ? effectiveAnthropicEffort(selectedOption.anthropicModel, coachEffort)
    : null;
  const selectedCursorReasoning = (selectedOption.cursorModel?.parameters ?? []).find(isCursorReasoningParameter);
  const selectedCursorBooleanValues = selectedCursorReasoning
    ? cursorBooleanParameterValues(selectedCursorReasoning)
    : null;
  const selectedCursorParameterValue = selectedOption.cursorModel && selectedCursorReasoning
    ? cursorModelParametersFor(cursorModelParams, selectedOption.cursorModel)
      .find((parameter) => parameter.id === selectedCursorReasoning.id)?.value
    : undefined;
  const selectedCursorReasoningLabel = selectedCursorReasoning && selectedCursorParameterValue
    ? cursorReasoningValueLabel(selectedCursorReasoning, selectedCursorParameterValue)
    : undefined;
  const triggerDetail = selectedAnthropicEffort
    ? `; effort ${selectedAnthropicEffort}`
    : selectedCursorParameterValue
      ? selectedCursorBooleanValues
        ? `; ${selectedCursorReasoningLabel?.toLowerCase()}`
        : `; effort ${selectedCursorParameterValue}`
      : chatGPTTriggerDetail ? `; ${chatGPTTriggerDetail}` : "";
  const triggerName = selectedChatGPT ? selectedOption.label : selectedOption.label.replace(/^Claude /, "");

  const closeMenu = useCallback((restoreFocus = false) => {
    setOpen(false);
    setQuery("");
    // Closed, the menu starts from the chosen model's provider next time.
    setLens(null);
    setShowsOlder(new Set());
    if (restoreFocus) triggerRef.current?.focus();
  }, []);

  useEffect(() => {
    if (!open) return;

    function handlePointerDown(event: PointerEvent) {
      if (event.target instanceof Node && !controlRef.current?.contains(event.target)) closeMenu();
    }

    function handleKeyDown(event: globalThis.KeyboardEvent) {
      if (event.key === "Escape") closeMenu(true);
    }

    document.addEventListener("pointerdown", handlePointerDown);
    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("pointerdown", handlePointerDown);
      document.removeEventListener("keydown", handleKeyDown);
    };
  }, [closeMenu, open]);

  useEffect(() => {
    const control = controlRef.current;
    const trigger = triggerRef.current;
    if (!open || !control || !trigger) return;

    const updateMobilePlacement = () => {
      const viewport = window.visualViewport;
      const viewportTop = viewport?.offsetTop ?? 0;
      const viewportHeight = viewport?.height ?? window.innerHeight;
      const viewportBottom = viewportTop + viewportHeight;
      const triggerRect = trigger.getBoundingClientRect();
      // Above the whole message box, so the menu never covers what is being typed.
      const anchorTop = trigger.closest(".coach-input-shell")?.getBoundingClientRect().top ?? triggerRect.top;
      const panelBottom = Math.max(
        viewportTop + 108,
        Math.min(anchorTop - 10, viewportBottom - 12),
      );
      const availableHeight = Math.max(96, Math.floor(panelBottom - viewportTop - 12));
      const bottomInset = Math.max(12, Math.floor(window.innerHeight - panelBottom));

      control.style.setProperty("--coach-model-mobile-max-height", `${availableHeight}px`);
      control.style.setProperty("--coach-model-mobile-bottom", `${bottomInset}px`);
    };

    updateMobilePlacement();
    window.addEventListener("resize", updateMobilePlacement);
    window.visualViewport?.addEventListener("resize", updateMobilePlacement);
    window.visualViewport?.addEventListener("scroll", updateMobilePlacement);
    return () => {
      window.removeEventListener("resize", updateMobilePlacement);
      window.visualViewport?.removeEventListener("resize", updateMobilePlacement);
      window.visualViewport?.removeEventListener("scroll", updateMobilePlacement);
      control.style.removeProperty("--coach-model-mobile-max-height");
      control.style.removeProperty("--coach-model-mobile-bottom");
    };
  }, [open]);

  async function saveModelPref(nextModelPref: string) {
    if (nextModelPref === modelPref || saving) return;
    if (!options.some((option) => option.value === nextModelPref && option.available)) return;

    const previousModelPref = modelPref;
    const previousLabel = selectedOption.label;
    // Optimistic: the mark shows the new model immediately and the composer
    // stays usable; a failed save rolls back with a notice.
    setModelPref(nextModelPref);
    setSaving(true);
    setError(null);
    onSavingChange(true);

    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ model_pref: nextModelPref }),
      });
      const data = (await response.json().catch(() => null)) as {
        model_pref?: string;
        error?: string;
      } | null;
      if (!response.ok) {
        throw new Error(data?.error || `Couldn't switch models (HTTP ${response.status}).`);
      }
      setModelPref(data?.model_pref || nextModelPref);
      // The /coach payload seeds this picker, and `staleTimes.dynamic` caches
      // it for 30s; clear it so navigating away and back shows the saved value.
      router.refresh();
    } catch (saveError) {
      setModelPref(previousModelPref);
      setError(
        `${(saveError instanceof Error ? saveError.message : "Couldn't switch models.")
          .replace(/[^.!?]$/, "$&.")} Still using ${previousLabel}.`,
      );
    } finally {
      setSaving(false);
      onSavingChange(false);
    }
  }

  async function saveCoachEffort(nextEffort: CoachEffort) {
    if (nextEffort === coachEffort || saving) return;

    const previousEffort = coachEffort;
    setCoachEffort(nextEffort);
    setSaving(true);
    setError(null);
    onSavingChange(true);

    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ coach_effort: nextEffort }),
      });
      const data = (await response.json().catch(() => null)) as {
        coach_effort?: CoachEffort;
        error?: string;
      } | null;
      if (!response.ok) {
        throw new Error(data?.error || `Couldn't change effort (HTTP ${response.status}).`);
      }
      setCoachEffort(data?.coach_effort || nextEffort);
      // See saveModelPref: the cached /coach payload seeds this picker.
      router.refresh();
    } catch (saveError) {
      setCoachEffort(previousEffort);
      setError(saveError instanceof Error ? saveError.message : "Couldn't change effort.");
    } finally {
      setSaving(false);
      onSavingChange(false);
    }
  }

  async function saveCursorParameter(
    model: CursorModelOption,
    parameter: CursorModelParameterDefinition,
    nextValue: string,
  ) {
    if (saving) return;
    const previousParams = cursorModelParams;
    const currentParams = cursorModelParametersFor(cursorModelParams, model);
    const nextParams = [
      ...currentParams.filter((candidate) => candidate.id !== parameter.id),
      { id: parameter.id, value: nextValue },
    ];
    setCursorModelParams({ ...cursorModelParams, [model.id]: nextParams });
    setSaving(true);
    setError(null);
    onSavingChange(true);

    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ cursor_model_params: { model_id: model.id, params: nextParams } }),
      });
      const data = (await response.json().catch(() => null)) as {
        cursor_model_params?: CursorModelParamsByModel;
        error?: string;
      } | null;
      if (!response.ok) {
        throw new Error(data?.error || `Couldn't change Cursor reasoning (HTTP ${response.status}).`);
      }
      setCursorModelParams(data?.cursor_model_params ?? { ...cursorModelParams, [model.id]: nextParams });
      // See saveModelPref: the cached /coach payload seeds this picker.
      router.refresh();
    } catch (saveError) {
      setCursorModelParams(previousParams);
      setError(saveError instanceof Error ? saveError.message : "Couldn't change Cursor reasoning.");
    } finally {
      setSaving(false);
      onSavingChange(false);
    }
  }

  /** A provider's mark beside its name when it can't answer: on its segment, and in a search result. */
  function brokenMark(provider: Provider): Mark | null {
    const state = health[provider];
    if (!state || state === "ready") return null;
    const icon = state === "notConfigured" ? <KeyRound size={12} strokeWidth={2.2} aria-hidden />
      : state === "unavailable" ? <WifiOff size={12} strokeWidth={2.2} aria-hidden />
        : <TriangleAlert size={12} strokeWidth={2.2} aria-hidden />;
    const danger = state === "outOfUsage" || state === "keyRejected" || state === "reauthorizationRequired";
    return { icon, danger, text: HEALTH_TITLE[state] };
  }

  function modelRow(option: ModelOption, showsProvider = false) {
    const selected = option.value === modelPref;
    const providerMark = showsProvider ? brokenMark(option.provider) : null;
    return (
      <button
        key={option.value}
        type="button"
        className={`coach-model-row${selected ? " is-selected" : ""}`}
        aria-pressed={selected}
        aria-label={`Select ${option.label}`}
        // Saving holds the choice without dropping keyboard focus.
        aria-disabled={saving || undefined}
        disabled={!option.available}
        title={option.available ? modelId(option.value) : option.provider === "ChatGPT"
          ? "This ChatGPT model is unavailable."
          : "Model is unverified or unavailable. Check provider access in Settings."}
        onClick={() => void saveModelPref(option.value)}
      >
        <span className="coach-model-row-mark" aria-hidden>
          {option.logo ? <ModelLogo kind={option.logo} /> : null}
        </span>
        <span className="coach-model-row-name">{option.label}</span>
        {showsProvider ? (
          <span className="coach-model-row-provider">
            {option.provider}
            {providerMark ? <MarkGlyph mark={providerMark} /> : null}
          </span>
        ) : null}
        <Check className="coach-model-row-check" size={15} strokeWidth={2.4} aria-hidden />
      </button>
    );
  }

  /** What one provider lists: why it can't answer and its fix, if it can't, then its models. */
  function providerPage(provider: Provider) {
    const listed = !searching && provider === lensProvider;
    const state = health[provider];
    const broken = state !== null && state !== "ready";
    const action = broken ? healthAction(state, provider) : null;
    const all = options.filter((option) => option.provider === provider);
    const split = showsOlder.has(provider)
      ? { latest: all, older: [] as ModelOption[] }
      : splitModelFamilies(all, modelPref);
    return (
      <div
        key={provider}
        className="coach-model-page"
        role="group"
        aria-label={`${provider} models`}
        // The other providers' lists stay laid out, out of sight, so the menu
        // is as tall as the tallest and choosing a provider never moves the control.
        aria-hidden={!listed || undefined}
        inert={!listed}
        data-listed={listed}
      >
        {broken ? <p className="coach-model-provider-note">{healthDetail(state, provider)}</p> : null}
        {action ? (
          <Link className="coach-model-provider-fix" href={SETTINGS_HREF[provider]}>
            {action}
            <ChevronRight size={14} strokeWidth={2.2} aria-hidden />
          </Link>
        ) : null}
        {state === null && listedCount[provider] === 0 ? (
          <p className="coach-model-provider-note is-quiet">Checking {provider} models…</p>
        ) : null}
        {split.latest.map((option) => modelRow(option))}
        {split.older.length > 0 ? (
          <button
            type="button"
            className="coach-model-older"
            aria-label={`Show ${split.older.length} older ${provider} models`}
            onClick={() => setShowsOlder((previous) => new Set(previous).add(provider))}
          >
            {split.older.length} older
            <ChevronDown size={13} strokeWidth={2.2} aria-hidden />
          </button>
        ) : null}
        {state === "ready" && listedCount[provider] === 0 ? (
          <p className="coach-model-provider-note is-quiet">No models listed.</p>
        ) : null}
        {foot()}
      </div>
    );
  }

  /** About the chosen model, whichever provider is listed: the label never changes, and the caption names the model. */
  function reasoning() {
    const option = selectedOption;
    let control: ReactNode = null;
    let caption: string;
    const anthropic = option.anthropicModel;
    const cursorReasoning = (option.cursorModel?.parameters ?? []).find(isCursorReasoningParameter);
    if (anthropic && anthropic.thinking !== "none" && anthropic.efforts.length > 1) {
      const current = effectiveAnthropicEffort(anthropic, coachEffort);
      control = (
        <ReasoningLevels
          stops={EFFORT_ORDER.filter((effort) => anthropic.efforts.includes(effort))
            .map((effort) => ({ value: effort, label: EFFORTS[effort].label }))}
          selected={current}
          busy={saving}
          onSelect={(value) => void saveCoachEffort(value as CoachEffort)}
        />
      );
      caption = reasoningCaption(option.label, EFFORTS[current].detail);
    } else if (option.cursorModel && cursorReasoning && cursorReasoning.values.length > 1) {
      const model = option.cursorModel;
      const chosen = cursorModelParametersFor(cursorModelParams, model)
        .find((parameter) => parameter.id === cursorReasoning.id)?.value;
      const boolean = cursorBooleanParameterValues(cursorReasoning);
      if (boolean) {
        const on = chosen === boolean.on.value;
        control = (
          <button
            type="button"
            role="switch"
            aria-checked={on}
            aria-disabled={saving || undefined}
            className="coach-model-switch"
            data-checked={on}
            onClick={() => {
              if (!saving) void saveCursorParameter(model, cursorReasoning, on ? boolean.off.value : boolean.on.value);
            }}
          >
            <span>Reason before answering</span>
            <span className="coach-model-switch-track" aria-hidden><span /></span>
          </button>
        );
      } else {
        control = (
          <ReasoningLevels
            stops={cursorReasoning.values.map((value) => ({
              value: value.value,
              label: cursorReasoningValueLabel(cursorReasoning, value.value),
            }))}
            selected={chosen ?? null}
            busy={saving}
            onSelect={(value) => void saveCursorParameter(model, cursorReasoning, value)}
          />
        );
      }
      caption = reasoningCaption(option.label, chosen ? cursorReasoningDetail(chosen) : "Model default");
    } else {
      caption = `${option.label} has no reasoning setting.`;
    }
    return (
      <div className="coach-model-reasoning">
        <h3 className="coach-model-section-label">Reasoning</h3>
        {control}
        <p className="coach-model-caption">{caption}</p>
      </div>
    );
  }

  /**
   * Reasoning and the recheck, straight under the listed models, so a short
   * list leaves no hole in the middle of the menu. Every page carries it (the
   * unlisted ones out of sight), so each page is as tall as its list plus the
   * foot and the tallest sets the menu's height. When the list has to scroll,
   * the foot holds at the bottom.
   */
  function foot() {
    return (
      <div className="coach-model-foot">
        {reasoning()}
        {needsRecheck ? (
          <button
            type="button"
            className="coach-model-recheck"
            disabled={loadingCatalogs || saving}
            onClick={refreshCatalogs}
          >
            Check providers again
          </button>
        ) : null}
      </div>
    );
  }

  const errorNotice = error ? <p className="coach-model-error" role="alert">{error}</p> : null;

  return (
    <div className="coach-model-control" ref={controlRef}>
      {context ? (
        <CoachContextMeter
          tokens={context.tokens}
          approximate={context.approximate}
          window={contextWindowFor(modelPref, selectedOption.anthropicModel?.max_input_tokens)}
        />
      ) : null}
      <button
        ref={triggerRef}
        type="button"
        className="coach-model-trigger"
        aria-label={`Coach model: ${selectedOption.label}${triggerDetail}${
          problem ? `; ${HEALTH_TITLE[problem].toLowerCase()}` : ""
        }`}
        aria-controls={menuId}
        aria-expanded={open}
        disabled={disabled || saving}
        title={error ?? selectedOption.label}
        onClick={() => {
          if (open) closeMenu();
          else {
            refreshCatalogs();
            setOpen(true);
          }
        }}
      >
        <span className={`coach-model-mark${problem ? " has-problem" : ""}`}>
          <span className="coach-model-mark-face">
            {selectedOption.logo ? (
              <ModelLogo kind={selectedOption.logo} />
            ) : (
              <span className="coach-model-trigger-name">{triggerName}</span>
            )}
          </span>
          {problem ? <span className="coach-model-badge" aria-hidden /> : null}
        </span>
        <ChevronDown className="coach-model-chevron" size={13} strokeWidth={2.2} aria-hidden />
      </button>

      {open ? (
        <div className="coach-model-menu" id={menuId} role="region" aria-label="Choose a model">
          <div className="coach-model-menu-heading">
            <h2 className="coach-model-menu-title">Model</h2>
            <span className="coach-model-status" role="status">
              {status ? (
                <>
                  <LoaderCircle size={15} strokeWidth={2} aria-hidden />
                  <span className="sr-only">{status}</span>
                </>
              ) : null}
            </span>
          </div>
          {errorNotice}
          {searchable ? (
            <label className="coach-model-search">
              <Search size={14} strokeWidth={1.8} aria-hidden />
              <input
                type="search"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder="Find a model"
                aria-label="Find a model"
                autoComplete="off"
              />
            </label>
          ) : null}
          {/* The control and every page stay laid out while searching, so the
              menu keeps its height and the field never moves under the typing;
              the matches take the control's place and the list's. */}
          <div className="coach-model-pages">
            <div className="coach-model-providers" aria-hidden={searching || undefined} inert={searching} data-hidden={searching}>
              <ChoiceControl
                name="Provider"
                options={providers.map((provider) => ({ value: provider, label: provider, mark: brokenMark(provider) }))}
                selected={lensProvider}
                onSelect={(provider) => setLens(provider)}
              />
            </div>
            {providers.map(providerPage)}
            {searching ? (
              <div className="coach-model-page is-search" role="group" aria-label="Matching models" data-listed>
                {results.map((option) => modelRow(option, true))}
                {results.length === 0 ? (
                  <p className="coach-model-provider-note is-quiet" role="status">
                    No models match “{trimmedQuery}”.
                  </p>
                ) : null}
                {foot()}
              </div>
            ) : null}
          </div>
        </div>
      ) : errorNotice}
    </div>
  );
}

type Mark = { icon: ReactNode; danger: boolean; text: string };

function MarkGlyph({ mark }: { mark: Mark }) {
  return <span className={`coach-model-health-mark${mark.danger ? " is-danger" : ""}`}>{mark.icon}</span>;
}

/**
 * A few fixed choices as one segmented control, the app's `ChoiceControl`:
 * a quiet track, the chosen segment in semibold ink on a thumb. Arrow keys
 * move between segments; Enter or Space chooses.
 */
function ChoiceControl<T extends string>({
  name,
  options,
  selected,
  onSelect,
  busy = false,
  className,
}: {
  name: string;
  options: { value: T; label: string; mark?: Mark | null }[];
  selected: T | null;
  onSelect: (value: T) => void;
  busy?: boolean;
  className?: string;
}) {
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  const focusIndex = Math.max(0, options.findIndex((option) => option.value === selected));

  function onKeyDown(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    const step = event.key === "ArrowRight" || event.key === "ArrowDown" ? 1
      : event.key === "ArrowLeft" || event.key === "ArrowUp" ? -1 : 0;
    if (!step) return;
    event.preventDefault();
    refs.current[(index + step + options.length) % options.length]?.focus();
  }

  return (
    <div className={`coach-segmented${className ? ` ${className}` : ""}`} role="radiogroup" aria-label={name}>
      {options.map((option, index) => {
        const checked = option.value === selected;
        return (
          <button
            key={option.value}
            ref={(node) => { refs.current[index] = node; }}
            type="button"
            role="radio"
            aria-checked={checked}
            aria-disabled={busy || undefined}
            aria-label={option.mark ? `${option.label}, ${option.mark.text}` : undefined}
            tabIndex={index === focusIndex ? 0 : -1}
            className="coach-segment"
            onClick={() => { if (!busy && !checked) onSelect(option.value); }}
            onKeyDown={(event) => onKeyDown(event, index)}
          >
            <span className="coach-segment-label" data-label={option.label}>{option.label}</span>
            {option.mark ? <MarkGlyph mark={option.mark} /> : null}
          </button>
        );
      })}
    </div>
  );
}

/** Reasoning levels: up to five as segments, more as one pop-up on the same track. Nothing is chosen while the model runs on its default. */
function ReasoningLevels({
  stops,
  selected,
  busy,
  onSelect,
}: {
  stops: { value: string; label: string }[];
  selected: string | null;
  busy: boolean;
  onSelect: (value: string) => void;
}) {
  if (stops.length <= SEGMENT_LIMIT) {
    return <ChoiceControl name="Reasoning" options={stops} selected={selected} busy={busy} onSelect={onSelect} />;
  }
  return (
    <span className="coach-segmented coach-model-levels-popup">
      <select
        aria-label="Reasoning"
        value={selected ?? ""}
        aria-disabled={busy || undefined}
        onChange={(event) => { if (!busy) onSelect(event.target.value); }}
      >
        {selected === null ? <option value="" disabled>Model default</option> : null}
        {stops.map((stop) => <option key={stop.value} value={stop.value}>{stop.label}</option>)}
      </select>
      <ChevronDown size={13} strokeWidth={2.2} aria-hidden />
    </span>
  );
}
