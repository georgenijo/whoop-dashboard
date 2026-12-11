"use client";

import type { QueuedTurn } from "./useChatSend";

/**
 * A message waiting behind a running reply, as in the app's
 * `QueuedMessageBubble`: it reads as the question it will become, its words
 * quieter, with one line under it saying it waits and offering to take it back.
 * It is not part of the transcript, so a history reload never touches it.
 */
export default function QueuedMessage({
  item,
  paused,
  onRemove,
}: {
  item: QueuedTurn;
  /** The queue waits for Resume (a failed reply, Stop, or another model). */
  paused: boolean;
  onRemove: (id: string) => void;
}) {
  const text = item.text.trim();
  return (
    <div className="coach-message-row user is-queued">
      <div className="coach-message user">
        {item.images.length > 0 ? (
          <div className="coach-message-attachments">
            {item.images.map((image, index) => (
              // The object URL is local and released by useChatSend.
              // eslint-disable-next-line @next/next/no-img-element
              <img
                key={image.id}
                className="coach-queued-image"
                src={image.previewUrl}
                alt={`Queued image ${index + 1}`}
              />
            ))}
          </div>
        ) : null}
        {text ? <p className="coach-question">{text}</p> : null}
        <p className="coach-queued-note">
          {paused ? "Queued, paused." : "Queued until Coach answers."}{" "}
          <button
            type="button"
            className="coach-queued-remove"
            onClick={() => onRemove(item.id)}
            aria-label={text ? `Remove queued message: ${text}` : "Remove queued message"}
          >
            Remove
          </button>
        </p>
      </div>
    </div>
  );
}
