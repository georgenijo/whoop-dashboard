"use client";

import { ListEnd, Mic, Paperclip, Square, X } from "lucide-react";
import {
  useEffect,
  useRef,
  useState,
  type ClipboardEvent,
  type DragEvent,
  type KeyboardEvent,
  type ReactNode,
  type RefObject,
} from "react";
import DictationRow from "./DictationRow";
import type { PendingChatImage } from "./useChatSend";
import { useDictation } from "./useDictation";

type Props = {
  input: string;
  setInput: (value: string) => void;
  loading: boolean;
  modelChanging: boolean;
  /** A reply finished but its images are still being saved; Send waits. */
  finishing?: boolean;
  /** The selected thread's history is still loading; sending waits for it. */
  threadLoading?: boolean;
  modelPicker: ReactNode;
  preparingImages: boolean;
  pendingImages: PendingChatImage[];
  savedDraftCount?: number;
  onRestoreSavedDraft?: () => void;
  /**
   * Why queued messages are waiting on the reader: a failed reply or Stop
   * paused them, or they were queued under another model.
   */
  queuePause?: "paused" | "model" | null;
  onResumeQueue?: () => void;
  onClearQueue?: () => void;
  attachmentError?: string | null;
  progressLabel?: string | null;
  inputRef: RefObject<HTMLTextAreaElement | null>;
  onAddImages: (files: File[]) => void;
  onRemoveImage: (id: string) => void;
  onSubmit: () => void;
  /** Abort the streaming reply. */
  onStop: () => void;
  onKeyDown: (e: KeyboardEvent<HTMLTextAreaElement>) => void;
};

export default function ChatInput({
  input,
  setInput,
  loading,
  modelChanging,
  finishing = false,
  threadLoading = false,
  modelPicker,
  preparingImages,
  pendingImages,
  savedDraftCount = 0,
  onRestoreSavedDraft,
  queuePause = null,
  onResumeQueue,
  onClearQueue,
  attachmentError,
  progressLabel,
  inputRef,
  onAddImages,
  onRemoveImage,
  onSubmit,
  onStop,
  onKeyDown,
}: Props) {
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [dragActive, setDragActive] = useState(false);
  const busy = loading || modelChanging || finishing || threadLoading;
  // While a reply runs the composer stays open: what is written next queues
  // behind it. Only a model save, a loading thread, or images being prepared
  // for the reply hold it.
  const replying = loading || finishing;
  const held = modelChanging || threadLoading || preparingImages;
  const hasDraft = Boolean(input.trim()) || pendingImages.length > 0;

  // Voice input puts its words after the draft, as in the app; the draft's
  // field grows to fit them and takes the focus back.
  const dictation = useDictation({
    read: () => input,
    write: (text) => {
      setInput(text);
      requestAnimationFrame(() => {
        const field = inputRef.current;
        if (!field) return;
        field.style.height = "auto";
        field.style.height = `${field.scrollHeight}px`;
        field.focus();
        field.setSelectionRange(text.length, text.length);
      });
    },
  });
  const dictating = dictation.active;
  const wasDictatingRef = useRef(false);

  useEffect(() => {
    if (input === "" && inputRef.current) {
      inputRef.current.style.height = "auto";
    }
  }, [input, inputRef]);

  // The row that took the focus is gone once dictation ends: give it back to the draft.
  useEffect(() => {
    if (wasDictatingRef.current && !dictating && dictation.phase !== "error") inputRef.current?.focus();
    wasDictatingRef.current = dictating;
  }, [dictating, dictation.phase, inputRef]);

  const addImageFiles = (files: File[]) => {
    if (files.length > 0) onAddImages(files);
  };

  const handlePaste = (event: ClipboardEvent<HTMLTextAreaElement>) => {
    const files = Array.from(event.clipboardData.items)
      .filter((item) => item.kind === "file" && item.type.startsWith("image/"))
      .map((item) => item.getAsFile())
      .filter((file): file is File => file !== null);
    if (files.length > 0) {
      event.preventDefault();
      if (!held) addImageFiles(files);
    }
  };

  const handleDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault();
    setDragActive(false);
    if (held) return;
    addImageFiles(
      Array.from(event.dataTransfer.files).filter((file) =>
        file.type.startsWith("image/"),
      ),
    );
  };

  const atLimit = pendingImages.length >= 3;
  // A model save is optimistic and non-blocking: the textarea stays editable
  // and only sending waits the moment it takes to land, so the next turn
  // runs on the model the user just picked.
  const statusLabel = dictation.phase === "preparing"
    ? "Getting dictation ready…"
    : dictation.phase === "recording"
      ? "Listening…"
      : dictation.phase === "transcribing"
        ? "Transcribing…"
        : preparingImages
    ? "Preparing images…"
    : finishing
      ? "Saving images…"
      : loading
        ? progressLabel ?? "Thinking…"
        : null;

  return (
    <div
      className={`coach-composer ${dragActive ? "is-dragging" : ""}`}
      onDragEnter={(event) => {
        event.preventDefault();
        if (!held) setDragActive(true);
      }}
      onDragOver={(event) => event.preventDefault()}
      onDragLeave={(event) => {
        const relatedTarget = event.relatedTarget;
        if (
          !(relatedTarget instanceof Node) ||
          !event.currentTarget.contains(relatedTarget)
        ) {
          setDragActive(false);
        }
      }}
      onDrop={handleDrop}
      onKeyDown={(event) => {
        if (dictating && event.key === "Escape") {
          event.preventDefault();
          dictation.cancel();
          return;
        }
        // Composer-wide, so it still works when focus sits on Stop itself.
        if (loading && event.key === "Escape") {
          event.preventDefault();
          onStop();
        }
      }}
    >
      {pendingImages.length > 0 ? (
        <>
          <div className="coach-attachment-previews" aria-label="Attached images">
            {pendingImages.map((image, index) => (
              <div className="coach-attachment-preview" key={image.id}>
                {/* The object URL is local and released by useChatSend. */}
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src={image.previewUrl}
                  alt={`Selected image ${index + 1}`}
                />
                <button
                  type="button"
                  onClick={() => onRemoveImage(image.id)}
                  aria-label={`Remove selected image ${index + 1}`}
                  disabled={held}
                >
                  <X size={13} aria-hidden />
                </button>
              </div>
            ))}
          </div>
        </>
      ) : null}
      {attachmentError ? (
        <p className="coach-attachment-error" role="alert">
          {attachmentError}
        </p>
      ) : null}
      {savedDraftCount > 0 ? (
        <button
          type="button"
          className="coach-message-retry"
          onClick={onRestoreSavedDraft}
          disabled={busy || Boolean(input) || pendingImages.length > 0}
        >
          Restore unsent draft{savedDraftCount > 1 ? ` (${savedDraftCount})` : ""}
        </button>
      ) : null}
      {queuePause ? (
        <div className="coach-queue-notice" role="status">
          <span>
            {queuePause === "model"
              ? "These were queued for a different model."
              : "Queued messages paused."}
          </span>
          <button type="button" className="coach-message-retry" onClick={onResumeQueue}>
            {queuePause === "model" ? "Send with this model" : "Resume"}
          </button>
          <button type="button" className="coach-message-retry" onClick={onClearQueue}>
            Clear
          </button>
        </div>
      ) : null}
      {dictation.error ? (
        <div className="coach-queue-notice" role="alert">
          <span>{dictation.error.message}</span>
          {dictation.error.retry ? (
            <button type="button" className="coach-message-retry" onClick={dictation.retry}>
              Try again
            </button>
          ) : null}
          <button
            type="button"
            className="coach-message-retry"
            aria-label="Dismiss dictation error"
            onClick={dictation.dismissError}
          >
            Dismiss
          </button>
        </div>
      ) : null}
      <div className={`coach-input-shell${dictating ? " is-dictating" : ""}`}>
        {dictating ? (
          <DictationRow
            phase={dictation.phase}
            levels={dictation.levels}
            elapsedSeconds={dictation.elapsedSeconds}
            onCancel={dictation.cancel}
            onConfirm={dictation.confirm}
          />
        ) : null}
        <input
          ref={fileInputRef}
          type="file"
          accept="image/jpeg,image/png,image/webp"
          multiple
          hidden
          onChange={(event) => {
            addImageFiles(Array.from(event.target.files ?? []));
            event.target.value = "";
          }}
        />
        <div className="coach-input-tools">
          <button
            type="button"
            className="coach-attach"
            onClick={() => fileInputRef.current?.click()}
            disabled={held || atLimit}
            aria-label="Attach images"
            aria-describedby={atLimit ? "coach-image-limit" : undefined}
            title={atLimit ? "You can attach up to 3 images." : "Attach images"}
          >
            <Paperclip size={18} strokeWidth={1.8} aria-hidden />
            <span className="sr-only">
              {pendingImages.length} of 3 images selected
            </span>
          </button>
        </div>
        <textarea
          ref={inputRef}
          value={input}
          onChange={(e) => {
            setInput(e.target.value);
            dictation.draftChanged();
            e.target.style.height = "auto";
            e.target.style.height = `${e.target.scrollHeight}px`;
          }}
          onKeyDown={(event) => {
            if (loading && event.key === "Escape") return;
            if (held && event.key === "Enter" && !event.shiftKey) {
              event.preventDefault();
              return;
            }
            onKeyDown(event);
          }}
          onPaste={handlePaste}
          placeholder="Ask Coach"
          rows={1}
          className="coach-input"
        />
        <div className="coach-input-submit-controls">
          {modelPicker}
          {dictation.available ? (
            // Shown only where the browser transcribes on the device.
            <button
              type="button"
              className="coach-dictate"
              aria-label="Dictate"
              title="Dictate"
              onClick={dictation.start}
              data-track="coach:dictate"
            >
              <Mic size={18} strokeWidth={1.9} aria-hidden />
            </button>
          ) : null}
          {loading && !hasDraft ? (
            <button
              type="button"
              className="coach-send is-stop"
              onClick={onStop}
              aria-label="Stop reply"
              title="Stop (Esc)"
              data-track="coach:stop"
            >
              <Square size={13} fill="currentColor" strokeWidth={0} aria-hidden />
            </button>
          ) : (
            <button
              type="button"
              className="coach-send"
              onClick={onSubmit}
              disabled={!hasDraft || held}
              aria-label={replying ? "Queue message" : "Send message"}
              title={replying ? "Queue until Coach answers" : undefined}
              data-track={replying ? "coach:queue" : "coach:send"}
            >
              {replying ? (
                <ListEnd size={18} strokeWidth={2.2} aria-hidden />
              ) : (
                <svg
                  width="17"
                  height="17"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2.4"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  aria-hidden="true"
                >
                  <path d="M12 19V5M5 12l7-7 7 7" />
                </svg>
              )}
            </button>
          )}
        </div>
      </div>
      <div className="coach-footer">
        <span id="coach-image-limit">
          {dictating
            ? "Enter to insert, Esc to cancel"
            : atLimit
            ? "3 image limit reached"
            : replying && hasDraft
              ? "Enter to queue, Shift+Enter for a new line"
              : "Enter to send, Shift+Enter for a new line"}
        </span>
        <span className="coach-composer-status" role="status" aria-live="polite">
          {statusLabel ? <span>{statusLabel}</span> : " "}
        </span>
      </div>
    </div>
  );
}
