// The contract between the page and the worker.
//
// Both halves used to spell these messages by hand, on both sides, as object literals: a field
// renamed in `worker.js` and not in `app.js` produced `undefined` at run time, and a reply the
// page did not recognise fell through a `switch` in silence. This file is the single description;
// it is checked at build time by `tsc` and at run time by the guards at the bottom.

import { isFromWorker as fromGuard, isToWorker as toGuard, sendToWorker as send } from "../../public/protocol.js";
export { PROTOCOL, BUILD, WASM_BUILD } from "../../public/protocol.js";

/** One file of a pack: the name the guest asks for, and its bytes. */
export type PackFile = [name: string, bytes: Uint8Array];

/** One saved image the page read back from storage, in the same shape the guest sees. */
export type SavedFile = [name: string, bytes: Uint8Array];

/** Native-endian ring header (16 i32) + planar left/right Float32 PCM, shared with the
 *  AudioWorklet when the page can. */
export type AudioRing = SharedArrayBuffer;

export type ToWorker =
  | {
      type: "load";
      /** The pack's folder, as the worker's wasm session reads its own files from it. */
      dir: string;
      module: string;
      width: number;
      height: number;
      files: PackFile[];
      saves: SavedFile[];
      /** `null` when the page is not cross-origin isolated and audio arrives as messages. */
      ring: AudioRing | null;
      /** Run the guest on the translating backend, or on the interpreter when false. */
      jit: boolean;
      /** Imported BBF faces: `[AEEFont designator, bytes]` pairs. */
      fonts?: Array<[number, Uint8Array]>;
      /** BREW generation / carrier override; "auto" leaves the core's default. */
      platform?: string;
      carrier?: string;
    }
  /** A key going down or coming up, by guest key code. */
  | { type: "press"; code: number; modifiers?: number }
  | { type: "release"; code: number; modifiers?: number }
  | { type: "repeat"; code: number; modifiers?: number }
  /** One applet event, with its two payload words. */
  | { type: "event"; evt: number; wp: number; dwp: number }
  /** A pointer contact: `event` is the guest `EVT_POINTER_*` code (down/move/up). */
  | { type: "pointer"; event: number; x: number; y: number }
    /** Queue observation and monotonic consumption, including chunks still in transit. */
    | { type: "buffered"; frames: number; consumed?: number }
  /** Ask for the session's current saved images. */
  | { type: "saves"; id: number }
  /** Hold the guest (no stepping, no audio) or let it continue. */
  | { type: "pause"; paused: boolean };

export type FromWorker =
  /** The session is up, and this is the rate its audio will arrive at. */
  | { type: "loaded"; rate: number; jit?: boolean }
  /** A finished frame, RGBA, copied out of the wasm heap. */
  | { type: "frame"; pixels: ArrayBuffer; width: number; height: number; generation: number }
  /** Stereo PCM, planar, when the page could not allocate a ring. */
  | { type: "audio"; left: ArrayBuffer; right: ArrayBuffer; frames: number }
  /** The answer to `saves`: one entry per image the guest wrote. */
  | { type: "saves"; id: number; files: Array<[name: string, bytes: Uint8Array]> }
  /** Anything the wasm session threw, as the worker saw it. */
  | { type: "error"; message: string };

export function isFromWorker(value: unknown): value is FromWorker { return fromGuard(value); }
export function isToWorker(value: unknown): value is ToWorker { return toGuard(value); }
export function sendToWorker(target: Worker, message: ToWorker, transfer: Transferable[] = []): void { send(target, message, transfer); }
