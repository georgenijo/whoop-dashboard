"use client";

import {
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  KeyRound,
  LoaderCircle,
  MessageSquare,
  Search,
} from "lucide-react";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useId, useMemo, useRef, useState } from "react";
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
import CoachContextMeter from "@/components/coach/CoachContextMeter";
import type { ThreadContext } from "@/components/coach/useChatSend";
import {
  CHATGPT_MODEL_STATUS_COPY,
  INITIAL_CHATGPT_CATALOG,
  fetchChatGPTModelCatalog,
  showChatGPTProvider,
} from "./chatgpt-model-catalog";

type ModelCatalogStatus =
  "loading" | "ready" | "not_configured" | "invalid_key" | "unavailable";

type ModelOption = {
  value: string;
  label: string;
  provider: "Anthropic" | "Cursor" | "ChatGPT";
  cursorModel?: CursorModelOption;
  anthropicModel?: AnthropicModelOption;
  available: boolean;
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

const EFFORT_OPTIONS: Array<{
  value: CoachEffort;
  label: string;
  description: string;
}> = [
  { value: "off", label: "None", description: "No extended reasoning" },
  { value: "low", label: "Low", description: "Fastest" },
  { value: "medium", label: "Medium", description: "Balanced" },
  { value: "high", label: "High", description: "Thorough" },
  { value: "xhigh", label: "Extra high", description: "More thorough" },
  { value: "max", label: "Max", description: "Deepest" },
];

function catalogCopy(provider: string, status: ModelCatalogStatus): string {
  switch (status) {
    case "loading": return `Checking ${provider} models…`;
    case "ready": return `${provider} models are ready.`;
    case "not_configured": return `Add ${provider === "Anthropic" ? "an" : "a"} ${provider} API key in Settings to enable models.`;
    case "invalid_key": return `${provider} rejected the configured API key. Update it in Settings.`;
    case "unavailable": return `${provider} model discovery is temporarily unavailable. Try opening this menu again.`;
  }
}

function canCustomize(option: ModelOption): boolean {
  if (!option.available) return false;
  if (option.anthropicModel) {
    return option.anthropicModel.thinking !== "none" &&
      option.anthropicModel.efforts.length > 1;
  }
  return ((option.cursorModel?.parameters ?? []).find(isCursorReasoningParameter)?.values.length ?? 0) > 1;
}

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
  const lastCustomizedModelPrefRef = useRef<string | null>(null);
  const customizationBackRef = useRef<HTMLButtonElement>(null);
  const restoreCustomizationFocusRef = useRef(false);
  const [localModelPref, setLocalModelPref] = useState(initialModelPref);
  const modelPref = controlledModelPref ?? localModelPref;
  const setModelPref = onModelPrefChange ?? setLocalModelPref;
  const [coachEffort, setCoachEffort] = useState(initialCoachEffort);
  const [cursorModelParams, setCursorModelParams] = useState(
    initialCursorModelParams,
  );
  const [cursorModels, setCursorModels] = useState<CursorModelOption[]>([]);
  const [catalogStatus, setCatalogStatus] =
    useState<ModelCatalogStatus>("loading");
  const [anthropicModels, setAnthropicModels] = useState<AnthropicModelOption[]>([]);
  const [anthropicStatus, setAnthropicStatus] = useState<ModelCatalogStatus>("loading");
  const [chatGPTCatalog, setChatGPTCatalog] = useState(INITIAL_CHATGPT_CATALOG);
  const catalogControllerRef = useRef<AbortController | null>(null);
  const [collapsedProviders, setCollapsedProviders] = useState({
    Anthropic: false,
    Cursor: false,
    ChatGPT: false,
  });
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState("");
  const [customizingModelPref, setCustomizingModelPref] = useState<
    string | null
  >(null);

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
          status: Exclude<ModelCatalogStatus, "loading">;
          models: AnthropicModelOption[] | CursorModelOption[];
        };
        if (controller.signal.aborted) return;
        if (provider === "anthropic") {
          setAnthropicModels(data.models as AnthropicModelOption[]);
          setAnthropicStatus(data.status);
        } else {
          setCursorModels(data.models as CursorModelOption[]);
          setCatalogStatus(data.status);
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
    const discovered: ModelOption[] = [
      ...anthropicModels.map((model) => ({
        value: `anthropic:${model.id}`,
        label: model.display_name,
        provider: "Anthropic" as const,
        anthropicModel: model,
        available: anthropicStatus === "ready",
      })),
      ...cursorModels.map((model) => ({
        value: `cursor:${model.id}`,
        label: model.display_name,
        provider: "Cursor" as const,
        cursorModel: model,
        available: catalogStatus === "ready",
      })),
      ...chatGPTCatalog.models.map((model) => ({
        value: `chatgpt:${model.id}`,
        label: model.display_name,
        provider: "ChatGPT" as const,
        available: chatGPTCatalog.status === "ready",
      })),
    ];
    if (!discovered.some((option) => option.value === modelPref)) {
      discovered.push({
        value: modelPref,
        label: modelPref.replace(/^(anthropic|cursor|chatgpt):/, ""),
        provider: modelPref.startsWith("chatgpt:") ? "ChatGPT"
          : modelPref.startsWith("cursor:") ? "Cursor" : "Anthropic",
        available: false,
      });
    }
    return discovered;
  }, [anthropicModels, anthropicStatus, cursorModels, catalogStatus, chatGPTCatalog, modelPref]);

  const selectedOption = options.find((option) => option.value === modelPref)!;
  const showChatGPT = showChatGPTProvider(chatGPTCatalog.status, modelPref);
  const providers = {
    Anthropic: {
      status: anthropicStatus,
      copy: catalogCopy("Anthropic", anthropicStatus),
      count: anthropicModels.length,
      settingsHref: "/settings#coach-byok",
    },
    Cursor: {
      status: catalogStatus,
      copy: catalogCopy("Cursor", catalogStatus),
      count: cursorModels.length,
      settingsHref: "/settings#coach-cursor-byok",
    },
    ChatGPT: {
      status: chatGPTCatalog.status,
      copy: CHATGPT_MODEL_STATUS_COPY[chatGPTCatalog.status],
      count: chatGPTCatalog.models.length,
      settingsHref: null,
    },
  };
  const selectedChatGPT = selectedOption.provider === "ChatGPT";
  const chatGPTTriggerDetail = selectedChatGPT
    ? !selectedOption.available && chatGPTCatalog.status !== "loading" ? "ChatGPT unavailable" : "ChatGPT plan"
    : null;
  const selectedAnthropicEffort = selectedOption.anthropicModel
    ? effectiveAnthropicEffort(selectedOption.anthropicModel, coachEffort)
    : null;
  const filteredOptions = useMemo(() => {
    const normalized = query.trim().toLowerCase();
    if (!normalized) return options;
    return options.filter((option) =>
      [option.label, option.provider, option.value]
        .join(" ")
        .toLowerCase()
        .includes(normalized),
    );
  }, [options, query]);
  const selectedCursorReasoning = (
    selectedOption.cursorModel?.parameters ?? []
  ).find(isCursorReasoningParameter);
  const selectedCursorBooleanValues = selectedCursorReasoning
    ? cursorBooleanParameterValues(selectedCursorReasoning)
    : null;
  const selectedCursorParameterValue =
    selectedOption.cursorModel && selectedCursorReasoning
      ? cursorModelParametersFor(
          cursorModelParams,
          selectedOption.cursorModel,
        ).find((parameter) => parameter.id === selectedCursorReasoning.id)
          ?.value
      : undefined;
  const selectedCursorReasoningLabel =
    selectedCursorReasoning && selectedCursorParameterValue
      ? cursorReasoningValueLabel(
          selectedCursorReasoning,
          selectedCursorParameterValue,
        )
      : undefined;
  const triggerDetail = selectedAnthropicEffort
    ? EFFORT_OPTIONS.find((option) => option.value === selectedAnthropicEffort)?.label
    : selectedCursorReasoningLabel ?? chatGPTTriggerDetail;

  useEffect(() => {
    if (!open) return;

    function handlePointerDown(event: PointerEvent) {
      if (
        event.target instanceof Node &&
        !controlRef.current?.contains(event.target)
      ) {
        restoreCustomizationFocusRef.current = false;
        setOpen(false);
        setQuery("");
        setCustomizingModelPref(null);
      }
    }

    function handleKeyDown(event: globalThis.KeyboardEvent) {
      if (event.key !== "Escape") return;
      if (customizingModelPref) {
        restoreCustomizationFocusRef.current = true;
        setCustomizingModelPref(null);
        return;
      }
      setOpen(false);
      setQuery("");
      triggerRef.current?.focus();
    }

    document.addEventListener("pointerdown", handlePointerDown);
    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("pointerdown", handlePointerDown);
      document.removeEventListener("keydown", handleKeyDown);
    };
  }, [customizingModelPref, open]);

  useEffect(() => {
    if (!open) return;

    if (customizingModelPref) {
      customizationBackRef.current?.focus();
      return;
    }

    if (restoreCustomizationFocusRef.current) {
      restoreCustomizationFocusRef.current = false;
      const target = Array.from(
        controlRef.current?.querySelectorAll<HTMLButtonElement>(
          ".coach-model-customize",
        ) ?? [],
      ).find(
        (button) =>
          button.dataset.modelPref === lastCustomizedModelPrefRef.current,
      );
      target?.focus();
    }
  }, [customizingModelPref, open]);

  useEffect(() => {
    const control = controlRef.current;
    const trigger = triggerRef.current;
    if (!open || !control || !trigger) return;

    const updateMobilePlacement = () => {
      const viewport = window.visualViewport;
      const viewportTop = viewport?.offsetTop ?? 0;
      const viewportLeft = viewport?.offsetLeft ?? 0;
      const viewportHeight = viewport?.height ?? window.innerHeight;
      const viewportWidth = viewport?.width ?? window.innerWidth;
      const viewportBottom = viewportTop + viewportHeight;
      const viewportRight = viewportLeft + viewportWidth;
      const triggerRect = trigger.getBoundingClientRect();
      const panelBottom = Math.max(
        viewportTop + 108,
        Math.min(triggerRect.top - 10, viewportBottom - 12),
      );
      const availableHeight = Math.max(
        96,
        Math.floor(panelBottom - viewportTop - 12),
      );
      const rightInset = Math.max(
        16,
        Math.floor(
          window.innerWidth - Math.min(triggerRect.right, viewportRight - 16),
        ),
      );
      const bottomInset = Math.max(
        12,
        Math.floor(window.innerHeight - panelBottom),
      );

      control.style.setProperty(
        "--coach-model-mobile-max-height",
        `${availableHeight}px`,
      );
      control.style.setProperty(
        "--coach-model-mobile-max-width",
        `${Math.max(1, Math.floor(viewportWidth - 32))}px`,
      );
      control.style.setProperty(
        "--coach-model-mobile-right",
        `${rightInset}px`,
      );
      control.style.setProperty(
        "--coach-model-mobile-bottom",
        `${bottomInset}px`,
      );
    };

    updateMobilePlacement();
    window.addEventListener("resize", updateMobilePlacement);
    window.visualViewport?.addEventListener("resize", updateMobilePlacement);
    window.visualViewport?.addEventListener("scroll", updateMobilePlacement);
    return () => {
      window.removeEventListener("resize", updateMobilePlacement);
      window.visualViewport?.removeEventListener(
        "resize",
        updateMobilePlacement,
      );
      window.visualViewport?.removeEventListener(
        "scroll",
        updateMobilePlacement,
      );
      control.style.removeProperty("--coach-model-mobile-max-height");
      control.style.removeProperty("--coach-model-mobile-max-width");
      control.style.removeProperty("--coach-model-mobile-right");
      control.style.removeProperty("--coach-model-mobile-bottom");
    };
  }, [open]);

  const customizingOption =
    options.find((option) => option.value === customizingModelPref) ?? null;
  const customizable = customizingOption && canCustomize(customizingOption);
  const customizingCursorReasoning =
    (customizingOption?.cursorModel?.parameters ?? []).find(
      isCursorReasoningParameter,
    ) ?? null;
  const customizingCursorBooleanValues = customizingCursorReasoning
    ? cursorBooleanParameterValues(customizingCursorReasoning)
    : null;
  const customizingCursorSelectedValue =
    customizingOption?.cursorModel && customizingCursorReasoning
      ? cursorModelParametersFor(
          cursorModelParams,
          customizingOption.cursorModel,
        ).find((parameter) => parameter.id === customizingCursorReasoning.id)
          ?.value
      : undefined;
  const customizingCursorReasoningEnabled = Boolean(
    customizingCursorBooleanValues &&
    customizingCursorSelectedValue === customizingCursorBooleanValues.on.value,
  );

  function closeMenu() {
    restoreCustomizationFocusRef.current = false;
    setOpen(false);
    setQuery("");
    setCustomizingModelPref(null);
  }

  async function saveModelPref(nextModelPref: string) {
    if (nextModelPref === modelPref || saving) return;
    if (!options.some((option) => option.value === nextModelPref && option.available)) return;

    const previousModelPref = modelPref;
    const previousLabel = selectedOption.label;
    // Optimistic: the trigger shows the new model immediately and the
    // composer stays usable; a failed save rolls back with a notice below.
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
        throw new Error(
          data?.error || `Couldn't switch models (HTTP ${response.status}).`,
        );
      }
      setModelPref(data?.model_pref || nextModelPref);
      // The /coach payload seeds this picker, and `staleTimes.dynamic` caches
      // it for 30s; clear it so navigating away and back shows the saved value.
      router.refresh();
    } catch (saveError) {
      setModelPref(previousModelPref);
      setError(
        `${(saveError instanceof Error
          ? saveError.message
          : "Couldn't switch models."
        ).replace(/[^.!?]$/, "$&.")} Still using ${previousLabel}.`,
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
        throw new Error(
          data?.error || `Couldn't change effort (HTTP ${response.status}).`,
        );
      }
      setCoachEffort(data?.coach_effort || nextEffort);
      // The /coach payload seeds this picker, and `staleTimes.dynamic` caches
      // it for 30s; clear it so navigating away and back shows the saved value.
      router.refresh();
    } catch (saveError) {
      setCoachEffort(previousEffort);
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Couldn't change effort.",
      );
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
    setCursorModelParams({
      ...cursorModelParams,
      [model.id]: nextParams,
    });
    setSaving(true);
    setError(null);
    onSavingChange(true);

    try {
      const response = await fetch("/api/settings", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          cursor_model_params: {
            model_id: model.id,
            params: nextParams,
          },
        }),
      });
      const data = (await response.json().catch(() => null)) as {
        cursor_model_params?: CursorModelParamsByModel;
        error?: string;
      } | null;
      if (!response.ok) {
        throw new Error(
          data?.error ||
            `Couldn't change Cursor reasoning (HTTP ${response.status}).`,
        );
      }
      setCursorModelParams(
        data?.cursor_model_params ?? {
          ...cursorModelParams,
          [model.id]: nextParams,
        },
      );
      // The /coach payload seeds this picker, and `staleTimes.dynamic` caches
      // it for 30s; clear it so navigating away and back shows the saved value.
      router.refresh();
    } catch (saveError) {
      setCursorModelParams(previousParams);
      setError(
        saveError instanceof Error
          ? saveError.message
          : "Couldn't change Cursor reasoning.",
      );
    } finally {
      setSaving(false);
      onSavingChange(false);
    }
  }

  return (
    <div className="coach-model-control" ref={controlRef}>
      {context ? (
        <CoachContextMeter
          tokens={context.tokens}
          approximate={context.approximate}
          window={contextWindowFor(
            modelPref,
            selectedOption.anthropicModel?.max_input_tokens,
          )}
        />
      ) : null}
      <button
        ref={triggerRef}
        type="button"
        className={`coach-model-trigger ${
          selectedOption.provider === "Cursor" ? "is-cursor" : ""
        }`}
        aria-label={`Coach model: ${selectedOption.label}${
          selectedAnthropicEffort
            ? `; effort ${selectedAnthropicEffort}`
            : selectedCursorParameterValue
              ? selectedCursorBooleanValues
                ? `; ${selectedCursorReasoningLabel?.toLowerCase()}`
                : `; effort ${selectedCursorParameterValue}`
              : chatGPTTriggerDetail ? `; ${chatGPTTriggerDetail}` : ""
        }`}
        aria-controls={menuId}
        aria-expanded={open}
        disabled={disabled || saving}
        title={error ?? providers[selectedOption.provider].copy}
        onClick={() => {
          if (open) closeMenu();
          else {
            refreshCatalogs();
            setOpen(true);
          }
        }}
      >
        <span className="coach-model-trigger-name">
          {selectedChatGPT ? selectedOption.label : selectedOption.label.replace(/^Claude /, "")}
        </span>
        {triggerDetail ? (
          <span className="coach-model-trigger-effort">
            {saving ? "Saving…" : triggerDetail}
          </span>
        ) : null}
        <ChevronDown
          className="coach-model-chevron"
          size={13}
          strokeWidth={1.8}
          aria-hidden
        />
      </button>

      {open ? (
        <div
          className="coach-model-menu"
          id={menuId}
          role="region"
          aria-label={
            customizingOption
              ? `${customizingOption.label} customization`
              : "Choose a model"
          }
        >
          {customizingOption && customizable ? (
            <>
              <div className="coach-model-customization-heading">
                <button
                  ref={customizationBackRef}
                  type="button"
                  onClick={() => {
                    restoreCustomizationFocusRef.current = true;
                    setCustomizingModelPref(null);
                  }}
                  aria-label="Back to models"
                >
                  <ChevronLeft size={16} strokeWidth={1.8} aria-hidden />
                </button>
                <span>
                  <small>Model settings</small>
                  <strong>{customizingOption.label}</strong>
                </span>
              </div>
              <div className="coach-effort-section">
                <div className="coach-effort-heading">
                  <span>Reasoning</span>
                  <small>For the next reply</small>
                </div>
                <div
                  className="coach-effort-options"
                  role={
                    customizingCursorBooleanValues ? undefined : "radiogroup"
                  }
                  aria-label={
                    customizingCursorBooleanValues
                      ? undefined
                      : "Thinking effort"
                  }
                >
                  {customizingOption.provider === "Cursor" &&
                  customizingOption.cursorModel &&
                  customizingCursorReasoning &&
                  customizingCursorBooleanValues ? (
                    <button
                      type="button"
                      role="switch"
                      aria-label="Reasoning"
                      aria-checked={customizingCursorReasoningEnabled}
                      className={
                        customizingCursorReasoningEnabled ? "is-selected" : ""
                      }
                      disabled={saving}
                      onClick={() =>
                        void saveCursorParameter(
                          customizingOption.cursorModel!,
                          customizingCursorReasoning,
                          customizingCursorReasoningEnabled
                            ? customizingCursorBooleanValues.off.value
                            : customizingCursorBooleanValues.on.value,
                        )
                      }
                    >
                      <span>
                        <strong>Reasoning</strong>
                        <small>
                          {customizingCursorReasoningEnabled
                            ? "On"
                            : "Off"}
                        </small>
                      </span>
                      {customizingCursorReasoningEnabled ? (
                        <Check size={14} strokeWidth={2.2} aria-hidden />
                      ) : null}
                    </button>
                  ) : (
                    (customizingOption.provider === "Anthropic"
                      ? EFFORT_OPTIONS.filter((option) =>
                          customizingOption.anthropicModel?.efforts.includes(option.value),
                        ).map((option) => ({
                          value: option.value,
                          label: option.label,
                          description: option.description,
                          selected: effectiveAnthropicEffort(customizingOption.anthropicModel!, coachEffort) === option.value,
                        }))
                      : (customizingCursorReasoning?.values ?? []).map(
                          (option) => {
                            const selected = cursorModelParametersFor(
                              cursorModelParams,
                              customizingOption.cursorModel!,
                            ).some(
                              (parameter) =>
                                parameter.id ===
                                  customizingCursorReasoning?.id &&
                                parameter.value === option.value,
                            );
                            return {
                              value: option.value,
                              label: option.display_name ?? option.value,
                              description:
                                option.value === "none" ||
                                option.value === "false"
                                  ? "Off"
                                  : option.value === "low"
                                    ? "Fastest"
                                    : option.value === "medium"
                                      ? "Balanced"
                                      : option.value === "high"
                                        ? "Thorough"
                                        : "Deepest",
                              selected,
                            };
                          },
                        )
                    ).map((option) => (
                      <button
                        key={option.value}
                        type="button"
                        role="radio"
                        aria-checked={option.selected}
                        className={option.selected ? "is-selected" : ""}
                        disabled={saving}
                        onClick={() => {
                          if (customizingOption.provider === "Anthropic") {
                            void saveCoachEffort(option.value as CoachEffort);
                          } else if (
                            customizingOption.cursorModel &&
                            customizingCursorReasoning
                          ) {
                            void saveCursorParameter(
                              customizingOption.cursorModel,
                              customizingCursorReasoning,
                              option.value,
                            );
                          }
                        }}
                      >
                        <span>
                          <strong>{option.label}</strong>
                          <small>{option.description}</small>
                        </span>
                        {option.selected ? (
                          <Check size={14} strokeWidth={2.2} aria-hidden />
                        ) : null}
                      </button>
                    ))
                  )}
                </div>
              </div>
            </>
          ) : (
            <>
              <div className="coach-model-menu-heading">
                <span>Models</span>
                <label className="coach-model-search">
                  <Search size={14} strokeWidth={1.8} aria-hidden />
                  <input
                    type="search"
                    value={query}
                    onChange={(event) => setQuery(event.target.value)}
                    placeholder="Search models"
                    aria-label="Search models"
                    autoComplete="off"
                  />
                </label>
              </div>
              <div
                className="coach-model-options"
                role="group"
                aria-label="Coach models"
              >
                {(["Anthropic", "Cursor", "ChatGPT"] as const).map((provider) => {
                  if (provider === "ChatGPT" && !showChatGPT) return null;
                  const providerOptions = filteredOptions.filter(
                    (option) => option.provider === provider,
                  );
                  const { status, copy, count, settingsHref } = providers[provider];
                  const expanded = Boolean(query.trim()) || !collapsedProviders[provider];
                  const sectionId = `${menuId}-${provider}`;

                  return (
                    <div
                      className="coach-model-option-group"
                      role="group"
                      aria-label={`${provider} models`}
                      key={provider}
                    >
                      <button
                        type="button"
                        className="coach-model-option-group-label"
                        aria-expanded={expanded}
                        aria-label={`${provider}${selectedOption.provider === provider ? `; selected model: ${selectedOption.label}` : ""}`}
                        aria-controls={sectionId}
                        onClick={() => setCollapsedProviders((previous) => ({ ...previous, [provider]: !previous[provider] }))}
                      >
                        {expanded ? <ChevronDown size={13} aria-hidden /> : <ChevronRight size={13} aria-hidden />}
                        <span>{provider}</span>
                        {selectedOption.provider === provider ? (
                          <small>Selected: {selectedOption.label}</small>
                        ) : null}
                      </button>
                      <div id={sectionId} hidden={!expanded}>
                        <div className="coach-model-option-group-rows">
                          {providerOptions.map((option) => {
                            const selected = option.value === modelPref;
                            return (
                              <div
                                key={option.value}
                                className={`coach-model-option ${
                                  selected ? "is-selected" : ""
                                }`}
                              >
                                <button
                                  type="button"
                                  aria-pressed={selected}
                                  aria-label={`Select ${option.label}`}
                                  className="coach-model-option-select"
                                  disabled={!option.available || saving}
                                  title={option.available ? undefined : provider === "ChatGPT"
                                    ? "This ChatGPT model is unavailable."
                                    : "Model is unverified or unavailable. Check provider access in Settings."}
                                  onClick={() => {
                                    closeMenu();
                                    void saveModelPref(option.value);
                                  }}
                                >
                                  <strong>{option.label}{!option.available ? " (unavailable)" : ""}</strong>
                                  <span
                                    className="coach-model-option-check"
                                    aria-hidden
                                  >
                                    {selected ? (
                                      <Check size={14} strokeWidth={2.2} />
                                    ) : null}
                                  </span>
                                </button>
                                {canCustomize(option) ? (
                                  <button
                                    type="button"
                                    className="coach-model-customize"
                                    data-model-pref={option.value}
                                    aria-label={`Customize ${option.label}`}
                                    aria-expanded={false}
                                    onClick={() => {
                                      lastCustomizedModelPrefRef.current =
                                        option.value;
                                      restoreCustomizationFocusRef.current =
                                        false;
                                      setCustomizingModelPref(option.value);
                                    }}
                                  >
                                    <ChevronRight
                                      size={15}
                                      strokeWidth={1.8}
                                      aria-hidden
                                    />
                                  </button>
                                ) : null}
                              </div>
                            );
                          })}
                        </div>
                        <div className={`coach-model-catalog-state is-${status}`}>
                          <span className="coach-model-catalog-icon" aria-hidden>
                            {status === "loading" ? <LoaderCircle size={15} />
                              : provider === "ChatGPT" ? <MessageSquare size={15} /> : <KeyRound size={15} />}
                          </span>
                          <span role="status">
                            <small>{copy}</small>
                            {status === "ready" && count === 0 ? <small>No models available.</small> : null}
                          </span>
                          {settingsHref ? <a href={settingsHref}>Settings</a> : null}
                        </div>
                      </div>
                    </div>
                  );
                })}
                {filteredOptions.length === 0 ? (
                  <div className="coach-model-empty" role="status">
                    No models match “{query.trim()}”
                  </div>
                ) : null}
              </div>
            </>
          )}
        </div>
      ) : null}

      {error ? (
        <span className="coach-model-error" role="alert">
          {error}
        </span>
      ) : null}
    </div>
  );
}
