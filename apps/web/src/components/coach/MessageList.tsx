"use client";

import { useCallback, useState } from "react";
import CoachImageLightbox from "./CoachImageLightbox";
import MessageBubble from "./MessageBubble";
import QueuedMessage from "./QueuedMessage";
import type { ComposerMessage } from "./useCoachThread";
import type { ComposerAttachment, QueuedTurn } from "./useChatSend";

type LightboxState = {
  attachments: ComposerAttachment[];
  index: number;
  returnFocus: HTMLButtonElement | null;
};

export default function MessageList({
  messages,
  onRetry,
  queued = [],
  queuePaused = false,
  onRemoveQueued,
}: {
  messages: ComposerMessage[];
  /** Offered on the last message when it is a failed reply. */
  onRetry?: () => void;
  /** Messages waiting for the running reply, shown after the transcript. */
  queued?: QueuedTurn[];
  queuePaused?: boolean;
  onRemoveQueued?: (id: string) => void;
}) {
  const [lightbox, setLightbox] = useState<LightboxState | null>(null);
  const closeLightbox = useCallback(() => setLightbox(null), []);
  const openLightbox = useCallback(
    (
      attachments: ComposerAttachment[],
      index: number,
      trigger: HTMLButtonElement,
    ) => setLightbox({ attachments, index, returnFocus: trigger }),
    [],
  );
  const changeLightboxIndex = useCallback(
    (index: number) =>
      setLightbox((current) => (current ? { ...current, index } : current)),
    [],
  );

  // A stored failure says why only while it is the last reply; once a later
  // failure or an answer follows, it is one quiet line, as in the app.
  const lastReply = messages.findLastIndex(
    (message) => message.role === "assistant" && !message.streaming,
  );
  const latestFailure = messages[lastReply]?.status === "error" ? lastReply : -1;

  return (
    <>
      {messages.map((message, index) => (
        <MessageBubble
          // Stable per message (db id, or a local id while optimistic), so a
          // streamed delta re-renders only the streaming bubble and inserting
          // or dropping a turn never remounts its neighbours.
          key={message.clientId}
          msg={message}
          onRetry={
            index === messages.length - 1 &&
            message.error &&
            message.error.retryable !== false
              ? onRetry
              : undefined
          }
          onAttachmentClick={openLightbox}
          quietFailure={message.status === "error" && index !== latestFailure}
        />
      ))}
      {queued.map((item) => (
        <QueuedMessage
          key={item.id}
          item={item}
          paused={queuePaused}
          onRemove={(id) => onRemoveQueued?.(id)}
        />
      ))}
      {lightbox ? (
        <CoachImageLightbox
          attachments={lightbox.attachments}
          index={lightbox.index}
          returnFocus={lightbox.returnFocus}
          onIndexChange={changeLightboxIndex}
          onClose={closeLightbox}
        />
      ) : null}
    </>
  );
}
