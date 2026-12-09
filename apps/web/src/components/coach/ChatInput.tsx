"use client";

import { Paperclip, Square, X } from "lucide-react";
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
import type { PendingChatImage } from "./useChatSend";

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

  useEffect(() => {
    if (input === "" && inputRef.current) {
      inputRef.current.style.height = "auto";
    }
  }, [input, inputRef]);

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
      if (!busy) addImageFiles(files);
    }
  };

  const handleDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault();
    setDragActive(false);
    if (busy) return;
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
  const statusLabel = preparingImages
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
        if (!busy) setDragActive(true);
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
                  disabled={busy}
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
      <div className="coach-input-shell">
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
        <textarea
          ref={inputRef}
          value={input}
          onChange={(e) => {
            setInput(e.target.value);
            e.target.style.height = "auto";
            e.target.style.height = `${e.target.scrollHeight}px`;
          }}
          onKeyDown={(event) => {
            if (loading && event.key === "Escape") return;
            if (busy && event.key === "Enter" && !event.shiftKey) {
              event.preventDefault();
              return;
            }
            onKeyDown(event);
          }}
          onPaste={handlePaste}
          placeholder="Ask about your recovery, sleep, strain..."
          rows={1}
          className="coach-input"
        />
        <div className="coach-input-toolbar">
          <div className="coach-input-tools">
            <button
              type="button"
              className="coach-attach"
              onClick={() => fileInputRef.current?.click()}
              disabled={busy || atLimit}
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
          <div className="coach-input-submit-controls">
            {modelPicker}
            {loading ? (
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
                disabled={
                  (!input.trim() && pendingImages.length === 0) || busy
                }
                aria-label="Send message"
                data-track="coach:send"
              >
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
              </button>
            )}
          </div>
        </div>
      </div>
      <div className="coach-footer">
        <span id="coach-image-limit">
          {atLimit
            ? "3 image limit reached"
            : "Enter to send · Shift+Enter for newline"}
        </span>
        <span className="coach-composer-status" role="status" aria-live="polite">
          {statusLabel ? <span>{statusLabel}</span> : " "}
        </span>
      </div>
    </div>
  );
}
