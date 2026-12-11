"use client";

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
  /** The account's time zone, for the thread list's day headings. */
  timeZone?: string;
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
  timeZone,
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
    handleRenameThread,
    handleKeyDown,
    badApiKey,
    dismissBadApiKey,
  } = useCoachThread(initialThreadId, initialThreads, initialMessages, initialContext, modelPref, setModelPref);

  const threadTitle = activeThread?.title?.trim() || "New chat";
  const threadMeta = activeThread ? formatCount(activeThread.message_count) : "";

  // While a reply is written its row says so, with the question it answers.
  const lastQuestion = [...messages].reverse().find((m) => m.role === "user");
  const replying = loading
    ? { threadId, question: lastQuestion?.content.replace(/\s+/g, " ").trim() || null }
    : null;

  const startersVisible = input.trim() === "" && pendingImages.length === 0;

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
          onRenameThread={handleRenameThread}
          timeZone={timeZone}
          replying={replying}
        />

        <section className="coach-chat">
          <div className={`coach-topbar${loading ? " is-live" : ""}`}>
            <div className="coach-title-block">
              <h1>{threadTitle}</h1>
              {threadMeta ? <span className="coach-subtitle">{threadMeta}</span> : null}
            </div>
            <button
              type="button"
              className="coach-mobile-threads"
              onClick={() => setMobileOpen(true)}
            >
              Threads
            </button>
          </div>
          {badApiKey ? <BadApiKeyBanner onDismiss={dismissBadApiKey} /> : null}
          <div
            className="coach-messages"
            ref={messagesRef}
            onScroll={onMessagesScroll}
          >
            {messages.length === 0 && threadLoad === "loading" ? (
              // History is on its way: the canvas and the composer, nothing
              // shaped like text and nothing that pulses.
              <div className="coach-empty" role="status" aria-label="Loading conversation" />
            ) : messages.length === 0 && threadLoad !== "idle" ? (
              <div className="coach-empty" role="status">
                <p className="coach-empty-copy">
                  Couldn’t load this conversation. Pick it again to retry.
                </p>
              </div>
            ) : messages.length === 0 ? (
              <div className="coach-empty">
                <h2 className="coach-empty-title">Ask Coach</h2>
                <p className="coach-empty-copy">
                  Reads your recovery, sleep, workouts and trends before answering.
                </p>
                {startersVisible ? (
                  <SuggestionChips
                    context={suggestionContext}
                    disabled={modelSaving}
                    onSelect={(text) => void send(text)}
                  />
                ) : null}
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
