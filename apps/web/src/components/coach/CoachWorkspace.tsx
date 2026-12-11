"use client";

import { useEffect, useRef, useState } from "react";
import { ArrowDown, PanelLeft, SquarePen } from "lucide-react";
import BadApiKeyBanner from "@/components/coach/BadApiKeyBanner";
import ChatInput from "@/components/coach/ChatInput";
import CoachGreeting from "@/components/coach/CoachGreeting";
import CoachModelPicker from "@/components/coach/CoachModelPicker";
import MessageList from "@/components/coach/MessageList";
import ThreadSidebar from "@/components/coach/ThreadSidebar";
import { LoadFailureView } from "@/components/coach-ds/LoadFailure";
import {
  type ChatMessage,
  type ThreadContext,
  type ThreadSummary,
  useCoachThread,
} from "@/components/coach/useCoachThread";
import { offerOpeningQuestion, takeOpeningQuestion } from "@/lib/coach/opening-question";
import type { CoachEffort } from "@/lib/coach/provider";
import type { CursorModelParamsByModel } from "@/lib/coach/cursor-model-params";

type CoachWorkspaceProps = {
  /** Null opens a blank new chat. */
  initialThreadId: number | null;
  initialThreads: ThreadSummary[];
  initialMessages: ChatMessage[];
  initialContext?: ThreadContext | null;
  initialModelPref: string;
  initialCoachEffort: CoachEffort;
  initialCursorModelParams: CursorModelParamsByModel;
  /** The account's time zone, for the day headings and the greeting. */
  timeZone?: string;
};

export default function CoachWorkspace({
  initialThreadId,
  initialThreads,
  initialMessages,
  initialContext = null,
  initialModelPref,
  initialCoachEffort,
  initialCursorModelParams,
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
    queue,
    queuePause,
    removeQueued,
    resumeQueue,
    clearQueue,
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
    threadLoadFailure,
    retryThreadLoad,
    context,
    handleCreateThread,
    handleSelectThread,
    handleDeleteThread,
    handleRenameThread,
    handleKeyDown,
    badApiKey,
    dismissBadApiKey,
  } = useCoachThread(initialThreadId, initialThreads, initialMessages, initialContext, modelPref, setModelPref);

  // A button elsewhere that already asked its question ("Review with Coach"
  // on Today) opened this blank chat: send it once, without a second click.
  const sendRef = useRef(send);
  useEffect(() => {
    sendRef.current = send;
  }, [send]);
  useEffect(() => {
    if (initialThreadId !== null) return;
    const question = takeOpeningQuestion();
    if (!question) return;
    let sent = false;
    const timer = window.setTimeout(() => {
      sent = true;
      void sendRef.current(question);
    }, 0);
    return () => {
      window.clearTimeout(timer);
      // Torn down before it went out (React's development double mount):
      // the next mount asks it instead.
      if (!sent) offerOpeningQuestion(question);
    };
  }, [initialThreadId]);

  // New chat, from the list or the top bar, leaves the caret in the composer.
  const startNewChat = async () => {
    await handleCreateThread();
    inputRef.current?.focus();
  };

  // A conversation names itself; a new chat shows no title, as in the app.
  const threadTitle = activeThread?.title?.trim() || null;

  // While a reply is written its row says so, with the question it answers.
  const lastQuestion = [...messages].reverse().find((m) => m.role === "user");
  const replying =
    loading && threadId !== null
      ? { threadId, question: lastQuestion?.content.replace(/\s+/g, " ").trim() || null }
      : null;

  return (
    <div className="coach-page">
      <div className="coach-shell">
        <ThreadSidebar
          threads={threads}
          activeThreadId={threadId}
          mobileOpen={mobileOpen}
          onMobileOpenChange={setMobileOpen}
          onCreateThread={startNewChat}
          onSelectThread={handleSelectThread}
          onDeleteThread={handleDeleteThread}
          onRenameThread={handleRenameThread}
          timeZone={timeZone}
          replying={replying}
        />

        <section className="coach-chat">
          <div className={`coach-topbar${loading ? " is-live" : ""}`}>
            <button
              type="button"
              className="coach-topbar-action coach-mobile-threads"
              aria-label="Conversations"
              onClick={() => setMobileOpen(true)}
            >
              <PanelLeft size={20} strokeWidth={1.8} aria-hidden />
            </button>
            {/* A new chat names itself only to screen readers; the heading
                still holds the middle, so New chat stays on the right. */}
            <h1 className="coach-title">
              {threadTitle ?? <span className="sr-only">New chat</span>}
            </h1>
            <button
              type="button"
              className="coach-topbar-action coach-mobile-new"
              aria-label="New chat"
              onClick={() => void startNewChat()}
            >
              <SquarePen size={20} strokeWidth={1.8} aria-hidden />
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
              <div className="coach-empty">
                <LoadFailureView
                  failure={threadLoadFailure}
                  subject="this conversation"
                  missing="This conversation may have been deleted."
                  onRetry={retryThreadLoad}
                />
              </div>
            ) : messages.length === 0 ? (
              // A new conversation: Coach's mark and one line, nothing to tap.
              <CoachGreeting timeZone={timeZone} />
            ) : (
              <MessageList
                messages={messages}
                // Like Send, Retry waits for a model save so it runs on the
                // model the user just picked.
                onRetry={loading || modelSaving ? undefined : () => void retry()}
                queued={queue}
                queuePaused={queuePause !== null}
                onRemoveQueued={removeQueued}
              />
            )}
          </div>
          {showJumpToLatest ? (
            <div className="coach-jump-latest-anchor">
              <button
                type="button"
                className="coach-jump-latest"
                aria-label="Latest reply"
                title="Latest reply"
                onClick={jumpToLatest}
              >
                <ArrowDown size={18} strokeWidth={2} aria-hidden />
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
            queuePause={queuePause}
            onResumeQueue={resumeQueue}
            onClearQueue={clearQueue}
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
