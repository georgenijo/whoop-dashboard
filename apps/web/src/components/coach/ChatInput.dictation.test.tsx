import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { createRef, useState, type ComponentProps } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import ChatInput from "./ChatInput";

type Handler = ((event?: unknown) => void) | null;

/** An on-device Web Speech recognizer, driven by the test. */
class FakeRecognition {
  static instances: FakeRecognition[] = [];
  static available = vi.fn(async (): Promise<string> => "available");
  static install = vi.fn(async (): Promise<boolean> => true);
  lang = "";
  continuous = false;
  interimResults = true;
  onstart: Handler = null;
  onresult: Handler = null;
  onerror: Handler = null;
  onend: Handler = null;
  start = vi.fn(() => {
    FakeRecognition.instances.push(this);
    queueMicrotask(() => this.onstart?.());
  });
  stop = vi.fn(() => queueMicrotask(() => this.onend?.()));
  abort = vi.fn();

  say(text: string) {
    this.onresult?.({ resultIndex: 0, results: [{ isFinal: true, 0: { transcript: text } }] });
  }
}
// Where the browser has it: on the prototype, so feature detection finds it.
Object.defineProperty(FakeRecognition.prototype, "processLocally", { value: false, writable: true });

const getUserMedia = vi.fn();
const track = { stop: vi.fn() };

beforeEach(() => {
  FakeRecognition.instances = [];
  FakeRecognition.available.mockReset().mockResolvedValue("available");
  FakeRecognition.install.mockReset().mockResolvedValue(true);
  getUserMedia.mockReset().mockResolvedValue({ getTracks: () => [track] });
  track.stop.mockReset();
  vi.stubGlobal("SpeechRecognition", FakeRecognition);
  Object.defineProperty(navigator, "mediaDevices", { value: { getUserMedia }, configurable: true });
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

function Composer({ initial = "", ...overrides }: { initial?: string } & Partial<ComponentProps<typeof ChatInput>>) {
  const [input, setInput] = useState(initial);
  return (
    <ChatInput
      input={input}
      setInput={setInput}
      loading={false}
      modelChanging={false}
      modelPicker={<button type="button">Model picker</button>}
      preparingImages={false}
      pendingImages={[]}
      inputRef={createRef<HTMLTextAreaElement>()}
      onAddImages={vi.fn()}
      onRemoveImage={vi.fn()}
      onSubmit={vi.fn()}
      onStop={vi.fn()}
      onKeyDown={vi.fn()}
      {...overrides}
    />
  );
}

function latest() {
  return FakeRecognition.instances.at(-1)!;
}

async function startDictating() {
  fireEvent.click(await screen.findByRole("button", { name: "Dictate" }));
  return screen.findByRole("button", { name: "Insert dictation" });
}

describe("ChatInput dictation", () => {
  it("offers the microphone only where the browser transcribes on the device", async () => {
    vi.unstubAllGlobals();
    const { unmount } = render(<Composer />);
    await act(async () => {});
    expect(screen.queryByRole("button", { name: "Dictate" })).toBeNull();
    unmount();

    vi.stubGlobal("SpeechRecognition", FakeRecognition);
    FakeRecognition.available.mockResolvedValue("unavailable");
    const second = render(<Composer />);
    await act(async () => {});
    expect(screen.queryByRole("button", { name: "Dictate" })).toBeNull();
    second.unmount();

    FakeRecognition.available.mockResolvedValue("downloadable");
    render(<Composer />);
    expect(await screen.findByRole("button", { name: "Dictate" })).toBeEnabled();
    expect(FakeRecognition.available).toHaveBeenLastCalledWith({ langs: [navigator.language], processLocally: true });
  });

  it("listens on the device and puts the words after the draft once the check is pressed", async () => {
    render(<Composer initial="How did I sleep?" />);
    const insert = await startDictating();
    const recognition = latest();
    expect(recognition).toMatchObject({ continuous: true, interimResults: false, processLocally: true, lang: navigator.language });
    expect(screen.getByRole("group", { name: "Dictation" })).toHaveTextContent("0:00");
    expect(screen.getByRole("status")).toHaveTextContent("Listening…");
    expect(screen.getByText("Enter to insert, Esc to cancel")).toBeInTheDocument();
    await waitFor(() => expect(insert).toHaveFocus());

    act(() => recognition.say("and what about my HRV"));
    fireEvent.click(insert);
    expect(screen.getByRole("button", { name: "Transcribing" })).toBeDisabled();
    await waitFor(() => expect(screen.getByRole("textbox")).toHaveValue("How did I sleep? and what about my HRV"));
    expect(screen.queryByRole("group", { name: "Dictation" })).toBeNull();
    expect(track.stop).toHaveBeenCalled();
    await waitFor(() => expect(screen.getByRole("textbox")).toHaveFocus());
  });

  it("fetches the language's on-device model first when the browser hasn't it", async () => {
    FakeRecognition.available.mockResolvedValue("downloadable");
    FakeRecognition.install.mockResolvedValue(false);
    render(<Composer />);
    fireEvent.click(await screen.findByRole("button", { name: "Dictate" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Dictation couldn’t get ready. Try again.");
    expect(FakeRecognition.install).toHaveBeenCalledWith({ langs: [navigator.language], processLocally: true });
    expect(FakeRecognition.instances).toHaveLength(0);

    FakeRecognition.install.mockResolvedValue(true);
    fireEvent.click(screen.getByRole("button", { name: "Try again" }));
    expect(await screen.findByRole("button", { name: "Insert dictation" })).toBeEnabled();
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("drops what was said on Cancel or Escape", async () => {
    render(<Composer initial="Draft" />);
    await startDictating();
    act(() => latest().say("never mind"));
    fireEvent.click(screen.getByRole("button", { name: "Cancel dictation" }));
    expect(latest().abort).toHaveBeenCalled();
    expect(screen.getByRole("textbox")).toHaveValue("Draft");
    await waitFor(() => expect(screen.getByRole("textbox")).toHaveFocus());

    await startDictating();
    act(() => latest().say("also never mind"));
    fireEvent.keyDown(screen.getByRole("button", { name: "Insert dictation" }), { key: "Escape" });
    expect(screen.queryByRole("group", { name: "Dictation" })).toBeNull();
    expect(screen.getByRole("textbox")).toHaveValue("Draft");
  });

  it("says when the microphone is blocked, with nothing to retry", async () => {
    getUserMedia.mockRejectedValue(new DOMException("Denied", "NotAllowedError"));
    render(<Composer />);
    fireEvent.click(await screen.findByRole("button", { name: "Dictate" }));
    expect(await screen.findByRole("alert")).toHaveTextContent(
      "Coach needs microphone access to dictate. Allow it in your browser’s site settings.",
    );
    expect(screen.queryByRole("button", { name: "Try again" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Dismiss dictation error" }));
    expect(screen.queryByRole("alert")).toBeNull();
    expect(screen.getByRole("button", { name: "Dictate" })).toBeEnabled();
  });

  it("keeps listening when the browser ends a long session, and fails one that ends at once", async () => {
    const now = vi.spyOn(Date, "now").mockReturnValue(10_000);
    render(<Composer />);
    const insert = await startDictating();
    const first = latest();
    act(() => first.say("first part"));
    now.mockReturnValue(40_000);
    await act(async () => first.onend?.());
    const second = latest();
    expect(second).not.toBe(first);
    await act(async () => {});
    act(() => second.say("second part"));
    fireEvent.click(insert);
    await waitFor(() => expect(screen.getByRole("textbox")).toHaveValue("first part second part"));

    await startDictating();
    await act(async () => latest().onend?.());
    expect(await screen.findByRole("alert")).toHaveTextContent("Recording stopped unexpectedly.");
    expect(screen.getByRole("button", { name: "Try again" })).toBeInTheDocument();
  });

  it("drops the words if the draft changed while listening", async () => {
    render(<Composer initial="Draft" />);
    const insert = await startDictating();
    act(() => latest().say("dictated"));
    fireEvent.change(screen.getByRole("textbox", { hidden: true }), { target: { value: "Typed instead" } });
    fireEvent.click(insert);
    await waitFor(() => expect(screen.queryByRole("group", { name: "Dictation" })).toBeNull());
    expect(screen.getByRole("textbox")).toHaveValue("Typed instead");
  });
});
