"use client";

import { Menu } from "lucide-react";
import { useState } from "react";
import BadApiKeyBanner from "@/components/coach/BadApiKeyBanner";
import ChatInput from "@/components/coach/ChatInput";
import CoachModelPicker from "@/components/coach/CoachModelPicker";
import MessageList from "@/components/coach/MessageList";
import SuggestionChips from "@/components/coach/SuggestionChips";
import ThreadSidebar from "@/components/coach/ThreadSidebar";
import {
  type ChatMessage,
  type ThreadContext,
  type ThreadSummary,
  useCoachThread,
} from "@/components/coach/useCoachThread";
import type { CoachEffort } from "@/lib/coach/provider";
import type { CoachSuggestionContext } from "@/lib/coach/suggestions";
import type { CursorModelParamsByModel } from "@/lib/coach/cursor-model-params";

type CoachWorkspaceProps = {
  initialThreadId: number;
  initialThreads: ThreadSummary[];
  initialMessages: ChatMessage[];
  initialContext?: ThreadContext | null;
  initialModelPref: string;
  initialCoachEffort: CoachEffort;
  initialCursorModelParams: CursorModelParamsByModel;
  suggestionContext?: CoachSuggestionContext;
};

function formatCount(n: number): string {
  return n === 1 ? "1 message" : `${n} messages`;
}

export default function CoachWorkspace({
  initialThreadId,
  initialThreads,
  initialMessages,
  initialContext = null,
  initialModelPref,
  initialCoachEffort,
  initialCursorModelParams,
  suggestionContext,
}: CoachWorkspaceProps) {
  const [modelSaving, setModelSaving] = useState(false);
  const [modelPref, setModelPref] = useState(initialModelPref);
  const {
    threads,
    threadId,
    messages,
    activeThread,
    input,
    setInput,
    loading,
    finishing,
    preparingImages,
    pendingImages,
    savedDraftCount,
    restoreSavedDraft,
    attachmentError,
    addImages,
    removeImage,
    progressLabel,
    mobileOpen,
    setMobileOpen,
    inputRef,
    messagesRef,
    onMessagesScroll,
    showJumpToLatest,
    jumpToLatest,
    send,
    stop,
    retry,
    threadLoad,
    context,
    handleCreateThread,
    handleSelectThread,
    handleDeleteThread,
    handleKeyDown,
    badApiKey,
    dismissBadApiKey,
  } = useCoachThread(initialThreadId, initialThreads, initialMessages, initialContext, modelPref, setModelPref);

  const threadTitle = activeThread?.title?.trim() || "New chat";
  const threadMeta = activeThread ? formatCount(activeThread.message_count) : "";

  return (
    <div className="coach-page">
      <div className="coach-shell">
        <ThreadSidebar
          threads={threads}
          activeThreadId={threadId}
          mobileOpen={mobileOpen}
          onMobileOpenChange={setMobileOpen}
          onCreateThread={handleCreateThread}
          onSelectThread={handleSelectThread}
          onDeleteThread={handleDeleteThread}
        />

        <section className="coach-chat">
          <div className={`coach-topbar${loading ? " is-live" : ""}`}>
            <div className="coach-title-block">
              <div className="coach-kicker">Conversation</div>
              <h1>{threadTitle}</h1>
              <div className="coach-subtitle">{threadMeta}</div>
            </div>
            <div className="coach-topbar-actions">
              <button
                type="button"
                className="coach-mobile-threads"
                onClick={() => setMobileOpen(true)}
              >
                <Menu size={16} strokeWidth={1.8} aria-hidden />
                Threads
              </button>
            </div>
          </div>
          {badApiKey ? <BadApiKeyBanner onDismiss={dismissBadApiKey} /> : null}
          <div
            className="coach-messages"
            ref={messagesRef}
            onScroll={onMessagesScroll}
          >
            {messages.length === 0 && threadLoad !== "idle" ? (
              <div className="coach-empty" role="status">
                <div className="coach-empty-copy">
                  {threadLoad === "loading"
                    ? "Loading conversation…"
                    : "Couldn't load this conversation. Pick it again to retry."}
                </div>
              </div>
            ) : messages.length === 0 ? (
              <div className="coach-empty">
                <div className="coach-empty-orb" aria-hidden="true">
                  <span />
                </div>
                <div className="coach-empty-mark">Coach</div>
                <div className="coach-empty-title">Ask anything about your health data</div>
                <div className="coach-empty-copy">
                  Keep one thread per topic. The sidebar stays with you across devices.
                </div>
                <SuggestionChips
                  context={suggestionContext}
                  disabled={modelSaving}
                  onSelect={(text) => void send(text)}
                />
              </div>
            ) : (
              <MessageList
                messages={messages}
                // Like Send, Retry waits for a model save so it runs on the
                // model the user just picked.
                onRetry={loading || modelSaving ? undefined : () => void retry()}
              />
            )}
          </div>
          {showJumpToLatest ? (
            <div className="coach-jump-latest-anchor">
              <button
                type="button"
                className="coach-jump-latest"
                onClick={jumpToLatest}
              >
                Jump to latest
              </button>
            </div>
          ) : null}

          <ChatInput
            input={input}
            setInput={setInput}
            loading={loading}
            modelChanging={modelSaving}
            finishing={finishing}
            threadLoading={threadLoad === "loading"}
            modelPicker={
              <CoachModelPicker
                initialModelPref={initialModelPref}
                modelPref={modelPref}
                onModelPrefChange={setModelPref}
                initialCoachEffort={initialCoachEffort}
                initialCursorModelParams={initialCursorModelParams}
                disabled={loading}
                onSavingChange={setModelSaving}
                context={context}
              />
            }
            preparingImages={preparingImages}
            pendingImages={pendingImages}
            savedDraftCount={savedDraftCount}
            onRestoreSavedDraft={restoreSavedDraft}
            attachmentError={attachmentError}
            progressLabel={progressLabel}
            inputRef={inputRef}
            onAddImages={addImages}
            onRemoveImage={removeImage}
            onSubmit={() => void send(input)}
            onStop={stop}
            onKeyDown={handleKeyDown}
          />
        </section>
      </div>
    </div>
  );
}
