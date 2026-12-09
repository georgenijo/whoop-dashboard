type ChatGPTModelCatalogStatus =
  | "loading"
  | "ready"
  | "not_configured"
  | "reauthorization_required"
  | "unavailable"
  | "unknown";

export type ChatGPTModelCatalog = {
  status: ChatGPTModelCatalogStatus;
  models: { id: string; display_name: string }[];
};

export const INITIAL_CHATGPT_CATALOG: ChatGPTModelCatalog = {
  status: "loading",
  models: [],
};

export const CHATGPT_MODEL_STATUS_COPY: Record<ChatGPTModelCatalogStatus, string> = {
  loading: "Checking ChatGPT models…",
  ready: "ChatGPT models use your ChatGPT plan limits.",
  not_configured: "Connect ChatGPT in Settings to use your plan’s models.",
  reauthorization_required: "Reconnect ChatGPT in Settings to use your plan in Coach.",
  unavailable: "ChatGPT models are temporarily unavailable.",
  unknown: "ChatGPT models are temporarily unavailable.",
};

export function showChatGPTProvider(status: ChatGPTModelCatalogStatus, modelPref: string): boolean {
  return modelPref.startsWith("chatgpt:") ||
    status === "ready" || status === "reauthorization_required" || status === "unavailable";
}

export async function fetchChatGPTModelCatalog(signal: AbortSignal): Promise<ChatGPTModelCatalog> {
  try {
    const response = await fetch("/api/me/chatgpt-models", { signal, cache: "no-store" });
    if (response.ok) {
      const data = (await response.json()) as ChatGPTModelCatalog | null;
      switch (data?.status) {
        case "not_configured":
        case "reauthorization_required":
        case "unavailable":
          return { status: data.status, models: [] };
        case "ready":
          if (Array.isArray(data.models) && data.models.every((model) =>
            typeof model?.id === "string" && typeof model.display_name === "string",
          )) return data;
      }
    }
  } catch {
    // A failed request leaves access unknown, including on older servers.
  }
  return { status: "unknown", models: [] };
}
