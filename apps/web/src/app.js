import { runtimeLog } from './shared/runtime-log.js';
import { releasePadPointer, clearPadPointers, rotatedKey, rotatedPadMap, blocksGameKey, gameInputAllowed } from './ui/player-input.js';
import { expandGameFiles } from './storage/game-archive.js';
import { Appearance } from './ui/appearance.js';
import { useDialogFocus } from "./ui/dialog-focus.js";
import { peekReleaseNotice, claimReleaseNotice, changeReleaseNoticePreference } from "./engine/release-notice.js";
import { ReleaseNotice } from "./ui/release-notice.js";
import releaseNoticeText from "../../../assets/release-notice.json?raw";
import { fitDisplay, guestPoint, normalizeRotation } from "./ui/display-geometry.js";
import { lockPlayerViewport } from "./ui/player-viewport.js";
import { diagnosticReport } from "./shared/diagnostics.js";
import { PressedKeys } from "./ui/pressed-keys.js";
import { WorkspaceShell } from "./ui/workspace-shell.js";
import { ApplicationManager } from "./ui/application-manager.js";
import { createImporter, moduleCandidates } from "./storage/pack-import.js";
import { createUpdateClient } from "./engine/update-client.js";
import { createFontClient } from "./engine/font-client.js";
import { html, LanguageContext } from "./ui/runtime.js";
import { formatError } from "./ui/messages.js";
import { formatBytes, formatWhen } from "./ui/format.js";
import { Pad, Keypad, Hud } from "./ui/player-controls.js";
import { SettingsScreen, AboutScreen } from "./ui/screens.js";
import { ControlsDialog } from "./ui/controls-dialog.js";
import { FontsDialog } from "./ui/fonts-dialog.js";
import { AppSettingsDialog, ImportChoiceDialog, ImportDialog, TextInputDialog, ManageDialog } from "./ui/library-dialogs.js";
import { SaveRecoveryDialog, UpdateToast } from "./ui/session-dialogs.js";
import { createEngine } from "./engine/session.js";
import { createLibrary } from "./storage/browser-library.js";
import { keyOf } from "./storage/paths.js";

// Browser application shell: compose services and route UI events through their public APIs.
import { render } from "preact";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "preact/hooks";
import { defaultPadMap, isAltGraph, keyLookup, normalizeKeymap, normalizePadMap, normalizePadPos, PAD_MAP_VERSION, resolveKey, upgradeLegacyPadMap } from "./controls.js";
import { makeT, resolveLang } from "./i18n.js";
import { readZip, MAX_ARCHIVE_BYTES } from "./storage/save-archive.js";


// The shell and host callbacks use the latest language; child components use LanguageContext.
let T = makeT("en");

// Internal errors carry short codes so the page can localise what it can; anything else keeps
// the message the host or the module produced rather than hiding it.
const errorText = (error) => formatError(error, T);

// ---------------------------------------------------------------------------------------------
// Guest input codes and the audio ring layout.
// ---------------------------------------------------------------------------------------------

const GAMEPAD_BUTTONS = {
  0: "ok", // A: select
  1: "back", // B: clear
  2: "ok",
  3: "back",
  4: "soft1", // LB: soft key 1
  5: "soft2", // RB: soft key 2
  8: "back",
  9: "ok",
};

const POINTER_DOWN = 0x050b;
const POINTER_MOVE = 0x050c;
const POINTER_UP = 0x050d;
const EVT_CHAR = 0x0104;
const EVT_UPDATECHAR = 0x0105;
const KB_SHIFT = 0x01;
const KB_CTRL = 0x04;
const KB_ALT = 0x10;

const brewModifiers = (event) => {
  const altGraph = isAltGraph(event);
  return (
    (event.shiftKey ? KB_SHIFT : 0) |
    (event.ctrlKey && !altGraph ? KB_CTRL : 0) |
    (event.altKey && !altGraph ? KB_ALT : 0)
  );
};

// ---------------------------------------------------------------------------------------------
// Persistence: OPFS for the pack's files, IndexedDB for the small records.
// ---------------------------------------------------------------------------------------------

const libraryStore = createLibrary();
const { persistSaves } = libraryStore;

// Per-app overrides (resolution, JIT backend), keyed by `keyOf`: a pack's own values beat the
// global settings when that pack starts. Kept out of the settings blob so forgetting a pack does
// not have to reach into another store.
const APPS_KEY = "quoin.apps";

function loadApps() {
  try {
    const stored = JSON.parse(localStorage.getItem(APPS_KEY) || "{}");
    return stored && typeof stored === "object" ? stored : {};
  } catch {
    return {};
  }
}

function saveApps(apps) {
  try {
    localStorage.setItem(APPS_KEY, JSON.stringify(apps));
  } catch {}
}

// When each pack was last started, keyed like `quoin.apps`. The packs record only when they were
// imported, so the library would otherwise call a game played daily "imported a month ago".
const RECENT_KEY = "quoin.recent";

function loadRecent() {
  try {
    const stored = JSON.parse(localStorage.getItem(RECENT_KEY) || "{}");
    return stored && typeof stored === "object" ? stored : {};
  } catch {
    return {};
  }
}

function markRecent(key) {
  const recent = loadRecent();
  recent[key] = Date.now();
  try {
    localStorage.setItem(RECENT_KEY, JSON.stringify(recent));
  } catch {}
  return recent;
}

// ---------------------------------------------------------------------------------------------
// Store-only ZIP, for downloading a game's saves.
// ---------------------------------------------------------------------------------------------

function download(blob, name) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

// ---------------------------------------------------------------------------------------------
// The engine: one worker, one audio context, one ring, and the current session.
// ---------------------------------------------------------------------------------------------

const engine = createEngine({ library: libraryStore, translate: (...args) => T(...args), download });
const fontClient = createFontClient({ isUpdatePending: () => engine.updateReady() });

// ---------------------------------------------------------------------------------------------
// Reading an imported folder.
// ---------------------------------------------------------------------------------------------

const importer = createImporter(libraryStore);
const { buildDraft, discardDraft, filesFromDrop, installBatch } = importer;

// ---------------------------------------------------------------------------------------------
// The page.
// ---------------------------------------------------------------------------------------------

const SETTINGS_KEY = "quoin.settings";

function loadSettings() {
  const coarse =
    (matchMedia && matchMedia("(pointer: coarse)").matches) || innerWidth < 720;
  const defaults = {
    volume: 80,
    muted: false,
    pad: coarse,
    showPressedKeys: false,
    padLayout: "keypad",
    padScale: 1,
    padOpacity: 1,
    padHaptic: true,
    gamepadIndex: "auto",
    gamepadStick: "left",
    integer: true,
    rotation: 0,
    lang: "auto",
    fontMode: "unicode",
    hud: false,
    sync: true,
    jit: true,
    keymap: normalizeKeymap(),
    padMap: normalizePadMap(),
    padPos: normalizePadPos(),
  };
  try {
    const stored = JSON.parse(localStorage.getItem(SETTINGS_KEY) || "{}");
    const clamp = (value, lo, hi, fallback) => {
      const n = Number(value);
      return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : fallback;
    };
    // A blob written before `padMapVersion` may still carry the pre-digit-code pad defaults
    // (clear sent AVK_END, soft keys sent AVK_1/AVK_2). Migrate them once, then remember that
    // later choices are deliberate even when they use one of those old numbers.
    const storedPadMap =
      Number(stored.padMapVersion) >= PAD_MAP_VERSION
        ? stored.padMap
        : upgradeLegacyPadMap(stored.padMap);
    return {
      ...defaults,
      ...stored,
      keymap: normalizeKeymap(stored.keymap),
      padMap: normalizePadMap(storedPadMap),
      padMapVersion: PAD_MAP_VERSION,
      padPos: normalizePadPos(stored.padPos),
      rotation: normalizeRotation(stored.rotation),
      padLayout: stored.padLayout === "gamepad" ? "gamepad" : "keypad",
      padScale: clamp(stored.padScale, 0.8, 1.4, 1),
      padOpacity: clamp(stored.padOpacity, 0.4, 1, 1),
      padHaptic: stored.padHaptic === undefined ? true : !!stored.padHaptic,
      gamepadIndex: stored.gamepadIndex == null ? "auto" : String(stored.gamepadIndex),
      gamepadStick: ["left", "right", "off"].includes(stored.gamepadStick)
        ? stored.gamepadStick
        : "left",
      fontMode: ["unicode", "en", "zh", "ja", "ko"].includes(stored.fontMode)
        ? stored.fontMode
        : "unicode",
    };
  } catch {
    return defaults;
  }
}

const fmtBytes = (bytes) => formatBytes(bytes, T);
const fmtWhen = (at) => formatWhen(at, T);

/**
 * The on-screen pad. A cross-shaped D-pad sits on the left and four round face buttons on the
 * right in a diamond: 1 (soft key 1) on top, 2 (soft key 2) to the left, OK on the right, B
 * (clear/back) at the bottom. Each slot still sends whatever guest code `map` gives it; the
 * labels name the slots, not the guest keys. The clusters are placed from `pos` in stage
 * fractions: the D-pad from the left edge, the face buttons from the right edge, both from the
 * bottom.
 */
function readRoute() {
  const match = /^#\/(settings|about)/.exec(location.hash);
  return match ? match[1] : "library";
}

const updateClient = createUpdateClient(engine);
const activateUpdate = updateClient.activate;

function App() {
  const [release, setRelease] = useState(() => peekReleaseNotice(releaseNoticeText));
  const [noticeOpen, setNoticeOpen] = useState(() => release.show);
  const [noticePreferenceError, setNoticePreferenceError] = useState(() => release.storageError === true);
  const setNoticeEnabled = async enabled => {
    const saved = await changeReleaseNoticePreference(!enabled);
    setNoticePreferenceError(!saved);
    if (saved) setRelease(current => ({ ...current, next: { ...current.next, disabled: !enabled } }));
  };
  useEffect(() => {
    let active = true;
    void claimReleaseNotice(releaseNoticeText).then(result => {
      if (!active) return;
      setRelease(result);
      setNoticePreferenceError(result.storageError === true);
      if (result.show && !engine.isRunning()) setNoticeOpen(true);
    });
    return () => { active = false; };
  }, []);
  const [library, setLibrary] = useState([]);
  const [libraryReady, setLibraryReady] = useState(false);
  const [status, setStatus] = useState("status.none");
  const [ready, setReady] = useState(false);
  const [saveRecovery, setSaveRecovery] = useState(null);
  const [starting, setStarting] = useState(false);
  const [settings, setSettings] = useState(loadSettings);
  const [route, setRoute] = useState(readRoute);
  const [paused, setPaused] = useState(false);
  const [barShown, setBarShown] = useState(true);
  const manuallyHiddenBar = useRef(false);
  const [draft, setDraft] = useState(null);
  const [importChoice, setImportChoice] = useState(null);
  const [importResults, setImportResults] = useState([]);
  const [bulkBusy, setBulkBusy] = useState(false);
  const bulkRunning = useRef(false);
  const [apps, setApps] = useState(loadApps);
  const [recent, setRecent] = useState(loadRecent);
  const [query, setQuery] = useState("");
  const [filter, setFilter] = useState("all");
  const [appDialog, setAppDialog] = useState(null);
  const [appControlsKey, setAppControlsKey] = useState(null);
  const [manage, setManage] = useState(null);
  const [textOpen, setTextOpen] = useState(false);
  const [controlsOpen, setControlsOpen] = useState(false);
  const [fontsOpen, setFontsOpen] = useState(false);
  const [fullscreen, setFullscreen] = useState(false);
  const [gamepads, setGamepads] = useState([]);
  const [updateReady, setUpdateReady] = useState(() => engine.updateReady());
  const [reading, setReading] = useState(null);
  const [padDown, setPadDown] = useState(new Set());
  const [stats, setStats] = useState({
    fps: 0,
    depth: null,
    depthMs: null,
    underruns: null,
    isolated: self.crossOriginIsolated,
    audio: "unavailable",
    size: null,
    jit: false,
  });

  const lang = resolveLang(settings.lang);
  T = makeT(lang);

  // The screen on show: settings is a route of its own; otherwise a running pack owns the page
  // and a stopped one shows the library. A URL that names the setting page survives a reload.
  const view =
    route === "settings" ? "settings" : route === "about" ? "about" : ready ? "play" : "library";
  const currentName = engine.current()?.module || null;
  const go = (name) => {
    location.hash = name === "library" ? "#/library" : `#/${name}`;
  };

  useEffect(() => {
    const onHash = () => setRoute(readRoute());
    addEventListener("hashchange", onHash);
    return () => removeEventListener("hashchange", onHash);
  }, []);

  useEffect(() => {
    document.documentElement.lang = lang;
    document.title = `${view === "play" ? currentName : view === "settings" ? T("settings.title") : view === "about" ? T("about.title") : T("lib.title")} · Quoin`;
  }, [lang, view, currentName]);

  useEffect(() => {
    if (view === "play") return lockPlayerViewport(window, document);
    window.scrollTo({ top: 0, behavior: "instant" });
  }, [view]);

  const canvasRef = useRef(null);
  const viewportRef = useRef(null);
  const stageRef = useRef(null);
  const pickerRef = useRef(null);
  const archivePickerRef = useRef(null);
  const [importPickerOpen, setImportPickerOpen] = useState(false);
  const padPointers = useRef(new Map());
  const downCodes = useRef(new Map());
  const canvasPointer = useRef(null);
  const canvasPoint = useRef({ x: 0, y: 0 });
  const startId = useRef(0);
  const fitRef = useRef(() => {});
  const gamepadCodes = useRef(new Set());
  const gamepadPerPad = useRef(new Map());
  const gamepadStick = useRef(new Map());
  const gamepadSignature = useRef("");
  const gamepadIndexRef = useRef("auto");
  gamepadIndexRef.current = settings.gamepadIndex || "auto";
  const gamepadStickModeRef = useRef("left");
  gamepadStickModeRef.current = settings.gamepadStick || "left";
  const importAbort = useRef(null);
  const importSeq = useRef(0);
  const rAF = useRef(0);
  const barTimer = useRef(0);
  const pausedRef = useRef(paused);
  pausedRef.current = paused;
  const viewRef = useRef(view);
  viewRef.current = view;
  const modalOpenRef = useRef(false);
  const inputModalOpen = !!(
    importPickerOpen ||
    reading ||
    noticeOpen ||
    controlsOpen ||
    fontsOpen ||
    appControlsKey ||
    appDialog ||
    manage ||
    saveRecovery ||
    textOpen ||
    importChoice ||
    draft
  );
  modalOpenRef.current = inputModalOpen;
  useDialogFocus([importPickerOpen && "import-picker", reading && "reading", controlsOpen && "controls", fontsOpen && "fonts", appControlsKey && "app-controls", appDialog && "app-settings", manage && "manage", textOpen && "text", importChoice && "import-choice", draft && "draft", saveRecovery && "recovery", noticeOpen && "release"].filter(Boolean).join("|"));
  const lastView = useRef(view);
  const toggleFullscreenRef = useRef(() => {});
  // The keyboard map a key event sees, from the latest settings; the listeners are added once.
  const activeKey = ready && engine.current() ? engine.current().key : null;
  const activeControls = activeKey ? apps[activeKey] || {} : {};
  const rotationRef = useRef(0);
  rotationRef.current = normalizeRotation(settings.rotation);
  const activePadMap = rotatedPadMap(normalizePadMap(activeControls.padMap || settings.padMap), settings.rotation);
  const activePadPos = normalizePadPos(activeControls.padPos || settings.padPos);
  const keysRef = useRef({});
  keysRef.current = keyLookup(activeControls.keymap || settings.keymap);
  const padMapRef = useRef(defaultPadMap());
  padMapRef.current = activePadMap;
  const padHapticRef = useRef(true);
  padHapticRef.current = settings.padHaptic !== false;

  const releaseCanvasPointer = () => {
    if (canvasPointer.current == null) return;
    canvasPointer.current = null;
    if (engine.getPointerDown()) {
      if (engine.isRunning()) {
        engine.pointer(POINTER_UP, canvasPoint.current.x, canvasPoint.current.y);
      }
      engine.setPointerDown(false);
    }
  };

  useLayoutEffect(() => {
    if (!inputModalOpen) return;
    downCodes.current.clear();engine.releaseAll();gamepadCodes.current.clear();gamepadPerPad.current.clear();gamepadStick.current.clear();padPointers.current.clear();releaseCanvasPointer();
  }, [inputModalOpen]);
  useLayoutEffect(() => {
    for (const code of gamepadCodes.current) engine.release(code);
    gamepadCodes.current.clear();gamepadPerPad.current.clear();gamepadStick.current.clear();
  }, [settings.gamepadIndex,settings.gamepadStick]);

  // Pointer tracking for the on-screen controls is page-wide, not per button: a finger that
  // slides from one key to the next (or off the pad) has to release the old key and press the
  // new one, and several fingers may hold different keys at once. Each pointer id maps to the
  // guest code it currently holds (or null while it rests between keys) and the box of that key
  // when it was taken. A move only changes the key after leaving that box by a few pixels: touch
  // points jitter at a key's edge, and hit-testing every tiny move used to release and press the
  // same key again (one tap looked like two). `pointerup` / `pointercancel` reach the window even
  // when the button captured the pointer, so one set of listeners covers touch, pen and mouse.
  useEffect(() => {
    const buzz = () => {
      if (padHapticRef.current && navigator.vibrate) {
        try {
          navigator.vibrate(8);
        } catch {}
      }
    };
    const boxOf = (button) => {
      const rect = button.getBoundingClientRect();
      return { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom };
    };
    const buttonAt = (x, y) => {
      const under = document.elementFromPoint(x, y);
      return under && under.closest
        ? under.closest(".pad button[data-code], .keypad button[data-code]")
        : null;
    };
    // A key keeps the pointer while it stays inside its box plus this margin. Leaving one key by
    // a couple of pixels (or the small gap between two keys) must not release it.
    const KEEP_PX = 8;
    const stillOnKey = (box, x, y) =>
      !!box &&
      x >= box.left - KEEP_PX &&
      x <= box.right + KEEP_PX &&
      y >= box.top - KEEP_PX &&
      y <= box.bottom + KEEP_PX;
    const takeKey = (entry, button) => {
      entry.code = Number(button.dataset.code);
      entry.box = boxOf(button);
      engine.press(entry.code);
      buzz();
    };
    const onMove = (event) => {
      const map = padPointers.current;
      const entry = map.get(event.pointerId);
      if (!entry) return;
      if (event.pointerType === "mouse" && event.buttons === 0) { releasePadPointer(map, event.pointerId, code => engine.release(code)); return; }
      const x = event.clientX;
      const y = event.clientY;
      if (entry.code != null && stillOnKey(entry.box, x, y)) return;
      const button = buttonAt(x, y);
      const code = button ? Number(button.dataset.code) : null;
      if (code === entry.code) {
        if (button && code != null) entry.box = boxOf(button);
        return;
      }
      if (entry.code != null) engine.release(entry.code);
      if (code == null || Number.isNaN(code)) {
        entry.code = null;
        entry.box = null;
      } else {
        takeKey(entry, button);
      }
    };
    const onEnd = (event) => {
      releasePadPointer(padPointers.current, event.pointerId, code => engine.release(code));
    };
    addEventListener("pointermove", onMove);
    addEventListener("pointerup", onEnd, true);
    addEventListener("pointercancel", onEnd, true);
    addEventListener("lostpointercapture", onEnd, true);
    return () => {
      removeEventListener("pointermove", onMove);
      removeEventListener("pointerup", onEnd, true);
      removeEventListener("pointercancel", onEnd, true);
      removeEventListener("lostpointercapture", onEnd, true);
    };
  }, []);

  const refresh = useCallback(async () => {
    try {
      setLibrary(await engine.listPacks());
    } catch (error) {
      console.warn("quoin: library unavailable", error);
    } finally {
      setLibraryReady(true);
    }
  }, []);

  useEffect(() => {
    return libraryStore.subscribe(() => { refresh(); setRecent(loadRecent()); });
  }, [refresh]);

  useEffect(() => {
    engine.listen((event) => {
      if (event.type === "status") setStatus(event.text);
      else if (event.type === "ready") {
        setReady(true);
        setStarting(false);
        setStatus("status.ready");
        refresh();
      } else if (event.type === "exit") {
        void leaveToLibrary();
      } else if (event.type === "error") {
        setReady(false);
        setStarting(false);
        setStatus(errorText(event.message));
      } else if (event.type === "save-error") {
        setStatus(T("status.saveFailed", { msg: errorText(event.message) }));
      } else if (event.type === "library") {
        refresh();
      } else if (event.type === "update") {
        setUpdateReady(true);
      }
    });
    engine.setSurface(canvasRef.current, stageRef.current);
    refresh();
  }, [refresh]);

  useEffect(() => engine.onHeld((codes) => setPadDown(codes)), []);

  const fit = useCallback(() => {
    const node = canvasRef.current;
    const wrap = stageRef.current;
    if (!node || !wrap || !node.width || !node.height) return;
    if (wrap.classList.contains("hidden")) return;
    const box = wrap.getBoundingClientRect();
    const style = getComputedStyle(wrap);
    const innerWidthPx =
      box.width - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    const innerHeightPx =
      box.height - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
    const layout = fitDisplay(node.width, node.height, innerWidthPx, innerHeightPx, settings.rotation, settings.integer);
    if (!layout) return;
    node.style.width = `${layout.canvasWidth}px`;
    node.style.height = `${layout.canvasHeight}px`;
    node.style.transform = `translate(-50%, -50%) rotate(${settings.rotation}deg)`;
    viewportRef.current.style.width = `${layout.width}px`;
    viewportRef.current.style.height = `${layout.height}px`;
  }, [settings.integer, settings.rotation, settings.padLayout, settings.padScale]);

  fitRef.current = fit;
  useEffect(() => {
    engine.setFit(() => fitRef.current());
  }, []);

  useEffect(() => {
    fit();
    const onResize = () => fit();
    addEventListener("resize", onResize);
    addEventListener("orientationchange", onResize);
    window.visualViewport?.addEventListener("resize", onResize);
    const observer = new ResizeObserver(onResize);
    if (stageRef.current) observer.observe(stageRef.current);
    return () => {
      observer.disconnect();
      removeEventListener("resize", onResize);
      removeEventListener("orientationchange", onResize);
      window.visualViewport?.removeEventListener("resize", onResize);
    };
  }, [fit, ready, view]);

  useEffect(() => {
    engine.setVolume(settings.volume / 100);
    engine.setMuted(settings.muted);
    engine.setSyncLock(settings.sync);
    engine.setJit(settings.jit);
    try {
      localStorage.setItem(SETTINGS_KEY, JSON.stringify(settings));
    } catch {}
  }, [settings.volume, settings.muted, settings.pad, settings.padLayout, settings.padScale, settings.padOpacity, settings.padHaptic, settings.gamepadIndex, settings.gamepadStick, settings.integer, settings.rotation, settings.hud, settings.sync, settings.jit, settings.keymap, settings.padMap, settings.padPos, settings.lang, settings.fontMode]);

  useEffect(() => {
    saveApps(apps);
  }, [apps]);

  // The player bar steps out of the way after two seconds of no input and comes back on the next
  // pointer move, tap or key. A paused game keeps it: the pause notice belongs on screen.
  const wakeBar = useCallback(() => {
    if (manuallyHiddenBar.current) return;
    setBarShown(true);
    clearTimeout(barTimer.current);
    if (view === "play" && !paused) {
      barTimer.current = setTimeout(() => setBarShown(false), 2000);
    }
  }, [view, paused]);

  useEffect(() => {
    if (view !== "play") {
      manuallyHiddenBar.current = false;
      clearTimeout(barTimer.current);
      setBarShown(true);
      return;
    }
    wakeBar();
    addEventListener("pointermove", wakeBar);
    addEventListener("pointerdown", wakeBar);
    addEventListener("keydown", wakeBar);
    return () => {
      clearTimeout(barTimer.current);
      removeEventListener("pointermove", wakeBar);
      removeEventListener("pointerdown", wakeBar);
      removeEventListener("keydown", wakeBar);
    };
  }, [view, wakeBar]);

  useEffect(() => {
    if (!settings.hud && view !== "about") return;
    setStats(engine.stats());
    const timer = setInterval(() => setStats(engine.stats()), 500);
    return () => clearInterval(timer);
  }, [settings.hud, ready, view]);

  useEffect(() => {
    let composing = false;
    const normalizedKey = (key) =>
      typeof key === "string" && key.length === 1 ? key.toLowerCase() : key;
    const keyId = (event) => event.code || normalizedKey(event.key) || "";
    const findHeld = (event) => {
      const id = keyId(event);
      const direct = downCodes.current.get(id);
      if (direct) return [id, direct];
      if (!event.code) {
        const want = normalizedKey(event.key);
        for (const [candidate, entry] of downCodes.current) {
          if (!entry.hadCode && normalizedKey(entry.key) === want) return [candidate, entry];
        }
        const noCode = Array.from(downCodes.current.entries()).filter(
          ([, entry]) => !entry.hadCode,
        );
        if (noCode.length === 1) return noCode[0];
      }
      return [null, null];
    };
    const dropInput = () => {
      composing = false;
      downCodes.current.clear();
      engine.releaseAll();
      gamepadCodes.current.clear();
      gamepadPerPad.current.clear();
      padPointers.current.clear();
      releaseCanvasPointer();
    };
    const sendChar = (event, modifiers) => {
      const altGraph = isAltGraph(event);
      if (
        event.isComposing ||
        event.metaKey ||
        (!altGraph && (event.ctrlKey || event.altKey)) ||
        event.repeat
      ) {
        return false;
      }
      const key = event.key;
      if (typeof key !== "string" || key.length === 0 || Array.from(key).length !== 1) {
        return false;
      }
      let sent = false;
      for (let at = 0; at < key.length; at++) {
        const code = key.charCodeAt(at);
        if (code >= 0x20 && code !== 0x7f) {
          engine.event(EVT_CHAR, code, modifiers);
          sent = true;
        }
      }
      return sent;
    };
    const onKeyDown = (event) => {
      if (blocksGameKey(event.target, event.key) || event.isComposing || modalOpenRef.current) return;
      const modifiers = brewModifiers(event);
      const plain = !event.ctrlKey && !event.altKey && !event.metaKey;
      const running = viewRef.current === "play" && engine.isRunning();
      const playing = running && !pausedRef.current;
      const mapped = running ? rotatedKey(resolveKey(keysRef.current, event), rotationRef.current) : null;
      const code = playing ? mapped : null;
      if (code != null) {
        event.preventDefault();
        // One press edge per physical key. A missing event.code falls back to the normalized
        // event.key so a modifier change between down and up cannot orphan the held entry.
        const id = keyId(event);
        const [, held] = findHeld(event);
        if (event.repeat) {
          if (held) engine.repeat(held.code, modifiers);
        } else if (!held) {
          downCodes.current.set(id, {
            code,
            modifiers,
            hadCode: !!event.code,
            key: event.key,
          });
          engine.press(code, modifiers);
        }
        // A printable key is also a character, as on the desktop bridge: the pack decides whether
        // it wants the AVK edge or the EVT_CHAR.
        sendChar(event, modifiers);
        return;
      }
      if (mapped != null) {
        // Paused: swallow the key so it cannot scroll the page, but send no input.
        event.preventDefault();
        return;
      }
      if (!running) return;
      // A key the player bound to a guest action above wins over the page's own shortcuts.
      if (plain && (event.key === "p" || event.key === "P")) {
        event.preventDefault();
        if (!event.repeat) togglePause();
        return;
      }
      if (plain && (event.key === "f" || event.key === "F")) {
        event.preventDefault();
        if (!event.repeat) void toggleFullscreenRef.current();
        return;
      }
      if (playing && sendChar(event, modifiers)) event.preventDefault();
    };
    const onKeyUp = (event) => {
      // Release the code captured on keydown: modifiers or a keymap edit can change what the key
      // resolves to while it is held, and releasing the new meaning would leave the old one down.
      const [heldId, held] = findHeld(event);
      if (held != null) {
        downCodes.current.delete(heldId);
        engine.release(held.code, held.modifiers);
        event.preventDefault();
        return;
      }
      if (blocksGameKey(event.target, event.key) || !engine.isRunning()) return;
      const code = resolveKey(keysRef.current, event);
      if (code != null) {
        // No keyboard hold was acquired; do not release a touch/gamepad owner.
        event.preventDefault();
      }
    };
    const compositionAllowed = (event) =>
      !blocksGameKey(event.target, event.key) &&
      !modalOpenRef.current &&
      viewRef.current === "play" &&
      engine.isRunning() &&
      !pausedRef.current;
    const onCompositionStart = (event) => {
      if (compositionAllowed(event)) composing = true;
    };
    const onCompositionUpdate = (event) => {
      if (!composing) return;
      const data = event.data || "";
      if (!data) return;
      const code = data.charCodeAt(data.length - 1);
      if (code >= 0x20 && code !== 0x7f) engine.event(EVT_UPDATECHAR, code, 0);
    };
    const onCompositionEnd = (event) => {
      if (!composing) return;
      composing = false;
      if (!compositionAllowed(event)) return;
      const data = event.data || "";
      for (let at = 0; at < data.length; at++) {
        const code = data.charCodeAt(at);
        if (code >= 0x20 && code !== 0x7f) engine.event(EVT_CHAR, code, 0);
      }
    };
    const onVisibility = () => {
      if (document.hidden) {
        dropInput();
        engine.saveInBackground();
      }
    };
    addEventListener("keydown", onKeyDown);
    addEventListener("keyup", onKeyUp);
    addEventListener("compositionstart", onCompositionStart);
    addEventListener("compositionupdate", onCompositionUpdate);
    addEventListener("compositionend", onCompositionEnd);
    addEventListener("blur", dropInput);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      removeEventListener("keydown", onKeyDown);
      removeEventListener("keyup", onKeyUp);
      removeEventListener("compositionstart", onCompositionStart);
      removeEventListener("compositionupdate", onCompositionUpdate);
      removeEventListener("compositionend", onCompositionEnd);
      removeEventListener("blur", dropInput);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, []);

  useEffect(() => {
    if (view === "play") return;
    downCodes.current.clear();
    engine.releaseAll();
    gamepadCodes.current.clear();
    gamepadPerPad.current.clear();
    padPointers.current.clear();
    releaseCanvasPointer();
  }, [view]);

  useEffect(() => {
    const previous = lastView.current;
    lastView.current = view;
    if (previous !== "play" || view === "play") return;
    if (!engine.isRunning() || pausedRef.current) return;
    pausedRef.current = true;
    setPaused(true);
    engine.setPaused(true);
  }, [view]);

  useEffect(() => {
    if (!ready || view !== "play" || paused || !navigator.wakeLock) return undefined;
    let cancelled = false;
    let lock = null;
    const acquire = async () => {
      if (document.visibilityState !== "visible") return;
      try {
        const held = await navigator.wakeLock.request("screen");
        if (cancelled) {
          await held.release();
          return;
        }
        lock = held;
      } catch {}
    };
    void acquire();
    const onVisibility = () => {
      if (!document.hidden && !lock) void acquire();
    };
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      cancelled = true;
      document.removeEventListener("visibilitychange", onVisibility);
      if (lock) {
        void lock.release().catch(() => {});
        lock = null;
      }
    };
  }, [ready, paused, view]);

  useEffect(() => {
    const onEscape = (event) => {
      if (event.key !== "Escape" || event.defaultPrevented) return;
      if (importPickerOpen) {
        setImportPickerOpen(false);
        event.preventDefault();
      } else if (reading) {
        if (importAbort.current) importAbort.current.abort();
        event.preventDefault();
      } else if (noticeOpen) {
        setNoticeOpen(false);
        event.preventDefault();
      } else if (saveRecovery) {
        setSaveRecovery(null);
        event.preventDefault();
      } else if (controlsOpen) {
        setControlsOpen(false);
        event.preventDefault();
      } else if (fontsOpen) {
        setFontsOpen(false);
        event.preventDefault();
      } else if (appControlsKey) {
        setAppControlsKey(null);
        event.preventDefault();
      } else if (appDialog) {
        setAppDialog(null);
        event.preventDefault();
      } else if (manage) {
        setManage(null);
        event.preventDefault();
      } else if (textOpen) {
        setTextOpen(false);
        event.preventDefault();
      } else if (importChoice) {
        setImportChoice(null);
        event.preventDefault();
      } else if (draft) {
        const discarded = draft;
        setDraft(null);
        void discardDraft(discarded);
        event.preventDefault();
      }
    };
    addEventListener("keydown", onEscape);
    return () => removeEventListener("keydown", onEscape);
  }, [importPickerOpen, reading, controlsOpen, fontsOpen, appControlsKey, appDialog, manage, textOpen, importChoice, draft, saveRecovery, noticeOpen]);

  useEffect(() => {
    const poll = () => {
      rAF.current = requestAnimationFrame(poll);
      const pads = navigator.getGamepads ? navigator.getGamepads() : [];
      const rawPads = Array.from(pads).filter((candidate) => candidate && candidate.connected);
      const connected = rawPads.map((candidate) => ({
        index: candidate.index,
        id: candidate.id || `Gamepad ${candidate.index}`,
      }));
      const signature = connected.map((pad) => `${pad.index}:${pad.id}`).join("|");
      if (signature !== gamepadSignature.current) {
        gamepadSignature.current = signature;
        gamepadStick.current.clear();
        setGamepads(connected);
      }
      if (!gameInputAllowed({running:engine.isRunning(),view:viewRef.current,paused:pausedRef.current,modal:modalOpenRef.current,hidden:document.hidden,focused:document.hasFocus?.()})) {
        for (const code of gamepadCodes.current) engine.release(code);
        gamepadCodes.current.clear();gamepadPerPad.current.clear();gamepadStick.current.clear();
        return;
      }
      const wanted = gamepadIndexRef.current;
      const selectedPads =
        wanted === "auto"
          ? rawPads
          : rawPads.filter((candidate) => String(candidate.index) === wanted);
      const now = new Set();
      const sticks = gamepadStick.current;
      const previousPerPad = gamepadPerPad.current;
      const nextPerPad = new Map();
      const stickMode = gamepadStickModeRef.current;
      if (selectedPads.length === 0) sticks.clear();
      for (const gamepad of selectedPads) {
        const map = padMapRef.current;
        const padNow = new Set();
        for (const [index, slot] of Object.entries(GAMEPAD_BUTTONS)) {
          if (gamepad.buttons[index] && gamepad.buttons[index].pressed) padNow.add(map[slot]);
        }
        if (gamepad.buttons[12] && gamepad.buttons[12].pressed) padNow.add(map.up);
        if (gamepad.buttons[13] && gamepad.buttons[13].pressed) padNow.add(map.down);
        if (gamepad.buttons[14] && gamepad.buttons[14].pressed) padNow.add(map.left);
        if (gamepad.buttons[15] && gamepad.buttons[15].pressed) padNow.add(map.right);
        if (stickMode !== "off") {
          const base = stickMode === "right" ? 2 : 0;
          const x = gamepad.axes[base] || 0;
          const y = gamepad.axes[base + 1] || 0;
          const stick = sticks.get(gamepad.index) || { x: 0, y: 0 };
          const direction = (value, previous) => {
            if (value <= -0.65) return -1;
            if (value >= 0.65) return 1;
            if (Math.abs(value) < 0.35) return 0;
            return previous;
          };
          stick.x = direction(x, stick.x);
          stick.y = direction(y, stick.y);
          sticks.set(gamepad.index, stick);
          if (stick.x < 0) padNow.add(map.left);
          if (stick.x > 0) padNow.add(map.right);
          if (stick.y < 0) padNow.add(map.up);
          if (stick.y > 0) padNow.add(map.down);
        }
        const before = previousPerPad.get(gamepad.index);
        let fresh = false;
        for (const code of padNow) {
          if (!before || !before.has(code)) {
            fresh = true;
            break;
          }
        }
        if (fresh && padHapticRef.current) {
          const actuator = gamepad.vibrationActuator;
          if (actuator && typeof actuator.playEffect === "function") {
            try {
              void actuator
                .playEffect("dual-rumble", {
                  duration: 25,
                  strongMagnitude: 0.15,
                  weakMagnitude: 0.35,
                })
                .catch(() => {});
            } catch {}
          }
        }
        nextPerPad.set(gamepad.index, padNow);
        for (const code of padNow) now.add(code);
      }
      gamepadPerPad.current = nextPerPad;
      for (const code of gamepadCodes.current) if (!now.has(code)) engine.release(code);
      for (const code of now) if (!gamepadCodes.current.has(code)) engine.press(code);
      gamepadCodes.current = now;
    };
    rAF.current = requestAnimationFrame(poll);
    return () => cancelAnimationFrame(rAF.current);
  }, []);

  useEffect(() => {
    const onChange = () => {
      setFullscreen(!!document.fullscreenElement);
      fit();
    };
    document.addEventListener("fullscreenchange", onChange);
    return () => document.removeEventListener("fullscreenchange", onChange);
  }, [fit]);

  useEffect(() => {
    const onHide = () => engine.saveInBackground();
    addEventListener("pagehide", onHide);
    return () => removeEventListener("pagehide", onHide);
  }, []);

  const applyEntry = async (entry, size) => {
    const id = ++startId.current;
    setStarting(true);
    setStatus("status.starting");
    setPaused(false);
    engine.setPaused(false);
    try {
      if (entry.kind === "cached") {
        const ov = apps[entry.meta.key] || {};
        const meta = {
          ...entry.meta,
          width: ov.width || entry.meta.width,
          height: ov.height || entry.meta.height,
          platform: ov.platform || "auto",
          carrier: ov.carrier || "auto",
        };
        const jit = ov.jit === "on" ? true : ov.jit === "off" ? false : settings.jit;
        engine.setJit(jit);
        setRecent(markRecent(entry.meta.key));
        await engine.loadCached(meta, settings.fontMode || "unicode");
      } else {
        const pack = { ...entry.pack, ...(size || {}) };
        engine.setJit(settings.jit);
        setRecent(markRecent(keyOf(pack)));
        await engine.startPack(pack, settings.fontMode || "unicode");
      }
    } catch (error) {
      if (id !== startId.current) return;
      setStarting(false);
      runtimeLog.record("error", { message: error }); setStatus(errorText(error));
      if (error?.saveFailure) setSaveRecovery(errorText(error));
    }
  };

  const requestStart = (entry, size) => {
    void applyEntry(entry, size);
  };

  const readDraft = async (files, candidate) => {
    const id = ++importSeq.current;
    if (importAbort.current) importAbort.current.abort();
    const controller = new AbortController();
    importAbort.current = controller;
    runtimeLog.record("import-start");
    setReading({ done: 0, total: files.length });
    setStatus(T("import.reading", { done: 0, total: files.length }));
    try {
      const draft = await buildDraft(
        files,
        candidate,
        (done, total) => {
          if (id !== importSeq.current) return;
          setReading({ done, total });
          setStatus(T("import.reading", { done, total }));
        },
        controller.signal,
      );
      if (id !== importSeq.current) { await discardDraft(draft); return null; }
      setStatus("status.none");
      return draft;
    } catch (error) {
      if (error && error.name === "AbortError") {
        if (id === importSeq.current) setStatus("status.none");
        return null;
      }
      throw error;
    } finally {
      if (id === importSeq.current) {
        importAbort.current = null;
        setReading(null);
      }
    }
  };

  const cancelImport = () => {
    if (importAbort.current) importAbort.current.abort();
  };

  const beginImport = async (files) => {
    if (files.length === 0 || importAbort.current) return;
    const controller = new AbortController();
    importAbort.current = controller;
    runtimeLog.record("import-start");
    setReading({ done: 0, total: files.length });
    try { files = await expandGameFiles(files, controller.signal); }
    catch (error) { runtimeLog.record("import-error",{message:error}); runtimeLog.record("error", { message: error }); setStatus(errorText(error)); return; }
    finally { importAbort.current = null; setReading(null); }
    if (controller.signal.aborted) return;
    const candidates = moduleCandidates(files);
    if (candidates.length === 0) {
      setStatus(errorText("noModule"));
      return;
    }
    if (candidates.length >= 1) {
      setImportChoice({ files, candidates });
      return;
    }
    try {
      const draft = await readDraft(files, candidates[0]);
      if (draft) setDraft(draft);
    } catch (error) {
      runtimeLog.record("error", { message: error }); setStatus(errorText(error));
    }
  };

  const onPick = async (event) => {
    const files = Array.from(event.target.files || []);
    event.target.value = "";
    setImportPickerOpen(false);
    await beginImport(files);
  };

  const onDropFiles = async (event) => {
    event.preventDefault();
    if (view !== "library") return;
    try {
      const files = await filesFromDrop(event.dataTransfer);
      await beginImport(files);
    } catch (error) {
      runtimeLog.record("error", { message: error }); setStatus(errorText(error));
    }
  };

  const chooseImport = async (candidates) => {
    const choice = importChoice;
    if (!choice) return;
    setImportChoice(null);
    try {
      const controller = new AbortController();
      importAbort.current = controller;
      setReading({ done: 0, total: candidates.length });
      const results = await installBatch(choice.files, candidates, (done, total) => setReading({ done, total }), controller.signal);
      setImportResults(results);
      runtimeLog.record("import-complete");
      for (const result of results) if (result.status === "failed") runtimeLog.record("import-error",{message:result.error});
      setStatus(T("batch.result", { imported: results.filter((result) => result.status === "imported").length, skipped: results.filter((result) => result.status === "skipped").length, failed: results.filter((result) => result.status === "failed").length }));
      await refresh();
    } catch (error) {
      runtimeLog.record("error", { message: error }); setStatus(errorText(error));
    } finally {
      importAbort.current = null;
      setReading(null);
    }
  };

  const exportDiagnostics = () => {
    const report = diagnosticReport({ privacyFiltered: runtimeLog.privacyEnabled(), logs: runtimeLog.snapshot(), version: typeof __QUOIN_VERSION__ !== "undefined" ? __QUOIN_VERSION__ : "dev", stats: engine.stats(), settings, library, status, imports: importResults,
      environment: { secureContext: isSecureContext, isolated: crossOriginIsolated, opfs: !!navigator.storage?.getDirectory, webLocks: !!navigator.locks, sharedArrayBuffer: typeof SharedArrayBuffer !== "undefined" } });
    download(new Blob([JSON.stringify(report, null, 2)], { type: "application/json" }), "quoin-diagnostics.json");
  };

  useEffect(() => {
    clearPadPointers(padPointers.current, code => engine.release(code));
  }, [settings.pad, settings.padLayout, settings.padMap]);

  useLayoutEffect(() => {
    // Both settings and the toolbar can rotate. Drop old-orientation holds before remapping.
    downCodes.current.clear();
    engine.releaseAll();
    gamepadCodes.current.clear();
    gamepadPerPad.current.clear();
    padPointers.current.clear();
    releaseCanvasPointer();
  }, [settings.rotation]);

  const onPadDown = (event, code) => {
    if (event.button !== 0) return;
    if (padPointers.current.has(event.pointerId)) return;
    if (pausedRef.current || modalOpenRef.current || !engine.isRunning()) return;
    event.preventDefault();
    const button = event.currentTarget;
    if (button && button.setPointerCapture) {
      try {
        button.setPointerCapture(event.pointerId);
      } catch {}
    }
    if (padHapticRef.current && navigator.vibrate) {
      try {
        navigator.vibrate(8);
      } catch {}
    }
    const rect = button.getBoundingClientRect();
    padPointers.current.set(event.pointerId, {
      code,
      box: { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom },
    });
    engine.press(code);
  };

  const rotateDisplay = () => {
    releaseCanvasPointer();
    setSettings(current => ({ ...current, rotation: (normalizeRotation(current.rotation) + 90) % 360 }));
  };

  const onCanvasDown = (event) => {
    if (!engine.isRunning() || modalOpenRef.current) return;
    if (pausedRef.current) return;
    if (event.button !== 0) return;
    if (canvasPointer.current != null) return;
    canvasPointer.current = event.pointerId;
    const rect = event.currentTarget.getBoundingClientRect();
    const { x, y } = guestPoint(event.clientX, event.clientY, rect, event.currentTarget.width, event.currentTarget.height, settings.rotation);
    canvasPoint.current = { x, y };
    engine.setPointerDown(true);
    engine.pointer(POINTER_DOWN, x, y);
    try {
      event.currentTarget.setPointerCapture(event.pointerId);
    } catch {}
    event.preventDefault();
  };
  const onCanvasMove = (event) => {
    if (canvasPointer.current !== event.pointerId) return;
    if (!engine.getPointerDown() || !engine.isRunning()) return;
    if (pausedRef.current) return;
    const rect = event.currentTarget.getBoundingClientRect();
    const { x, y } = guestPoint(event.clientX, event.clientY, rect, event.currentTarget.width, event.currentTarget.height, settings.rotation);
    canvasPoint.current = { x, y };
    engine.pointer(POINTER_MOVE, x, y);
  };
  const onCanvasUp = (event) => {
    if (canvasPointer.current !== event.pointerId) return;
    canvasPointer.current = null;
    if (!engine.getPointerDown() || !engine.isRunning()) return;
    engine.setPointerDown(false);
    if (pausedRef.current) return;
    const rect = event.currentTarget.getBoundingClientRect();
    const { x, y } = guestPoint(event.clientX, event.clientY, rect, event.currentTarget.width, event.currentTarget.height, settings.rotation);
    canvasPoint.current = { x, y };
    engine.pointer(POINTER_UP, x, y);
  };
  const onCanvasCancel = (event) => {
    if (event.pointerId != null && canvasPointer.current !== event.pointerId) return;
    releaseCanvasPointer();
  };

  const toggleFullscreen = async () => {
    try {
      if (document.fullscreenElement) await document.exitFullscreen();
      else await stageRef.current.requestFullscreen();
    } catch (error) {
      setStatus(T("status.fullscreenFailed", { msg: (error && error.message) || error }));
    }
  };
  toggleFullscreenRef.current = toggleFullscreen;

  const togglePause = () => {
    if (!engine.isRunning()) return;
    const next = !pausedRef.current;
    pausedRef.current = next;
    setPaused(next);
    if (next) {
      downCodes.current.clear();
      engine.releaseAll();
      padPointers.current.clear();
      gamepadCodes.current.clear();
      gamepadPerPad.current.clear();
      releaseCanvasPointer();
    }
    runtimeLog.record(next ? "pause" : "resume");
    engine.setPaused(next);
  };

  const leaveToLibrary = async () => {
    startId.current += 1;
    try {
      if (!(await engine.leavePack())) return;
    } catch (error) {
      setStatus(T("status.saveFailed", { msg: errorText(error) }));
      if (error?.saveFailure) setSaveRecovery(errorText(error));
      return;
    }
    releaseCanvasPointer();
    downCodes.current.clear();
    padPointers.current.clear();
    gamepadCodes.current.clear();
    gamepadPerPad.current.clear();
    setPaused(false);
    setStarting(false);
    setReady(false);
    setStatus("status.none");
    setBarShown(true);
    go("library");
    refresh();
  };


  const handleBulk = async (action, targets) => {
    if (bulkRunning.current || !targets.length) return;
    if (action === "delete" && !confirm(T("bulk.confirmDelete", { count: targets.length }))) return;
    bulkRunning.current = true;
    setBulkBusy(true);
    try {
      if (action === "backup") {
        const count = await engine.backupSavesOf(targets);
        setStatus(T("bulk.backedUp", { count }));
      } else {
        const removed = new Set();
        const failures = [];
        for (const meta of targets) {
          try { await engine.forgetPack(meta); removed.add(meta.key); }
          catch (error) { failures.push(`${meta.module}: ${errorText(error)}`); }
        }
        setApps((current) => Object.fromEntries(Object.entries(current).filter(([key]) => !removed.has(key))));
        setStatus(T("bulk.deleted", { count: removed.size, failed: failures.length }) + (failures.length ? ` ${failures.join("; ")}` : ""));
      }
    } catch (error) { runtimeLog.record("error", { message: error }); setStatus(errorText(error)); }
    finally { await refresh(); bulkRunning.current = false; setBulkBusy(false); }
  };

  const playedAtOf = (meta) => recent[meta.key] || meta.updated || 0;
  const needle = query.trim().toLowerCase();
  const shown = library
    .filter((meta) => !needle || `${meta.module} ${meta.sourcePath || meta.dir || ""} ${meta.installId || ""}`.toLowerCase().includes(needle))
    .filter((meta) => {
      if (filter === "recent") return Date.now() - playedAtOf(meta) < 14 * 86400000;
      if (filter === "saves") return meta.saveBytes > 0;
      if (filter === "custom") return !!apps[meta.key];
      return true;
    })
    .sort((a, b) => playedAtOf(b) - playedAtOf(a));

  return html`
    <${LanguageContext.Provider} value=${T}>
      <${Appearance} playing=${ready} />
      <${WorkspaceShell} view=${view} count=${library.length} starting=${starting} status=${status} ready=${ready}
        currentName=${currentName} paused=${paused} barShown=${barShown} fullscreen=${fullscreen}
        onHideBar=${() => { manuallyHiddenBar.current = true; clearTimeout(barTimer.current); setBarShown(false); }}
        onShowBar=${() => { manuallyHiddenBar.current = false; wakeBar(); }}
        onNavigate=${(name) => name === "library" && ready ? void leaveToLibrary() : go(name)}
        onBack=${view === "play" ? () => void leaveToLibrary() : () => go("library")}
        onImport=${() => setImportPickerOpen(true)} onPause=${togglePause}
        padVisible=${settings.pad} keysVisible=${settings.showPressedKeys}
        onTogglePad=${() => setSettings((current) => ({ ...current, pad: !current.pad }))}
        onToggleKeys=${() => setSettings((current) => ({ ...current, showPressedKeys: !current.showPressedKeys }))}
        onDiagnostics=${exportDiagnostics}
        onText=${() => setTextOpen(true)} onFullscreen=${toggleFullscreen}
        rotation=${settings.rotation} onRotate=${rotateDisplay}>
        ${view === "library" && html`<${ApplicationManager}
          library=${library} shown=${shown} libraryReady=${libraryReady} recent=${recent} apps=${apps} settings=${settings}
          query=${query} filter=${filter} starting=${starting || bulkBusy} busy=${bulkBusy} onBulk=${handleBulk} onQuery=${setQuery} onFilter=${setFilter}
          onImport=${() => setImportPickerOpen(true)} onDrop=${onDropFiles}
          onStart=${(meta) => requestStart({ kind: "cached", meta })}
          onSettings=${setAppDialog} onManage=${setManage} onEmulatorSettings=${() => go("settings")} onControls=${() => setControlsOpen(true)} onFonts=${() => setFontsOpen(true)} />`}
        ${view === "library" && importResults.length > 0 && html`<details class="import-results"><summary>${T("batch.result", { imported: importResults.filter((item) => item.status === "imported").length, skipped: importResults.filter((item) => item.status === "skipped").length, failed: importResults.filter((item) => item.status === "failed").length })}</summary><ul>${importResults.map((item) => html`<li><strong>${item.module}</strong><span>${T(`batch.${item.status}`)}${item.error ? ` · ${errorText(item.error)}` : ""}</span></li>`)}</ul></details>`}
        ${view === "settings" &&
        html`<${SettingsScreen}
          settings=${settings}
          gamepads=${gamepads}
          onChange=${setSettings}
          onControls=${() => setControlsOpen(true)}
          onFonts=${() => setFontsOpen(true)}
          onAbout=${() => go("about")}
        />`}
        ${view === "about" && html`<${AboutScreen} stats=${stats} onExport=${exportDiagnostics} noticeAvailable=${!!release.notice} onNotice=${() => setNoticeOpen(true)} noticeEnabled=${!release.next?.disabled} onNoticeEnabled=${setNoticeEnabled} noticePreferenceError=${noticePreferenceError} />`}
        <div
          class=${`stage-wrap ${view === "play" ? "in-play" : "hidden"}${ready && settings.pad && settings.padLayout !== "gamepad" ? " with-keypad" : ""}`}
          ref=${stageRef}
          style=${{ "--pad-scale": settings.padScale, "--pad-opacity": settings.padOpacity }}
        >
          <div class="game-viewport" ref=${viewportRef}><canvas
            ref=${canvasRef}
            tabindex="0"
            onPointerDown=${onCanvasDown}
            onPointerMove=${onCanvasMove}
            onPointerUp=${onCanvasUp}
            onPointerCancel=${onCanvasCancel}
            onLostPointerCapture=${onCanvasCancel}
          ></canvas></div>
          ${fullscreen &&
          html`<div class="fullscreen-actions"><button onClick=${rotateDisplay} title=${T("player.rotate", { angle: settings.rotation })} aria-label=${T("player.rotate", { angle: settings.rotation })}>↻ ${settings.rotation}°</button><button onClick=${toggleFullscreen}>
            ${T("player.exitFullscreen")}
          </button></div>`}
          ${fullscreen && updateReady && html`<${UpdateToast} onActivate=${activateUpdate} />`}
          ${fullscreen && saveRecovery && html`<${SaveRecoveryDialog} onRetry=${engine.persistNow} onExport=${engine.exportCurrentSaves} message=${saveRecovery} onClose=${() => setSaveRecovery(null)} />`}
          ${ready &&
          settings.pad &&
              (settings.padLayout === "gamepad"
            ? html`<${Pad}
                down=${padDown}
                onDown=${onPadDown}
                map=${activePadMap}
                pos=${activePadPos}
              />`
            : html`<${Keypad}
                down=${padDown}
                onDown=${onPadDown}
                map=${activePadMap}
              />`)}
          ${settings.showPressedKeys && html`<${PressedKeys} down=${padDown} />`}
          ${settings.hud && html`<${Hud} stats=${stats} />`}
        </div>
      <//>
      ${importPickerOpen && html`<div class="overlay"><section class="modal" role="dialog" aria-modal="true"><h2>${T('picker.title')}</h2><p>${T('picker.hint')}</p><div class="actions"><button onClick=${()=>archivePickerRef.current?.click()}>${T('picker.files')}</button><button onClick=${()=>pickerRef.current?.click()}>${T('picker.folder')}</button><button onClick=${()=>setImportPickerOpen(false)}>${T('text.cancel')}</button></div></section></div>`}
      <input ref=${archivePickerRef} type="file" multiple style="display:none" onChange=${onPick} />
      <input
        ref=${pickerRef}
        type="file"
        webkitdirectory
        multiple
        style="display:none"
        onChange=${onPick}
      />
      ${draft &&
      html`<${ImportDialog}
        draft=${draft}
        onCancel=${() => {
          const discarded = draft;
          setDraft(null);
          void discardDraft(discarded);
        }}
        onStart=${(size) => {
          const exists = library.some((meta) => meta.key === keyOf(draft));
          if (exists && !confirm(T("confirm.replacePack", { module: draft.module }))) return;
          const entry = { kind: "import", pack: { ...draft, replaceExisting: exists } };
          const overrides = {};
          if (size.platform !== "auto") overrides.platform = size.platform;
          if (size.carrier !== "auto") overrides.carrier = size.carrier;
          if (Object.keys(overrides).length > 0) {
            setApps((current) => ({ ...current, [keyOf(draft)]: overrides }));
          }
          setDraft(null);
          requestStart(entry, size);
        }}
      />`}
      ${importChoice &&
      html`<${ImportChoiceDialog}
        candidates=${importChoice.candidates}
        onPick=${chooseImport}
        onCancel=${() => setImportChoice(null)}
      />`}
      ${controlsOpen &&
      html`<${ControlsDialog}
        settings=${settings}
        onChange=${setSettings}
        onClose=${() => setControlsOpen(false)}
      />`}
      ${fontsOpen && html`<${FontsDialog} library=${libraryStore} client=${fontClient} onClose=${() => setFontsOpen(false)} />`}
      ${textOpen &&
      html`<${TextInputDialog}
        onClose=${() => setTextOpen(false)}
        onSend=${(text) => {
          if (pausedRef.current) return;
          for (const char of text) {
            for (let at = 0; at < char.length; at++) {
              const code = char.charCodeAt(at);
              if (code >= 0x20 && code !== 0x7f) engine.event(EVT_CHAR, code, 0);
            }
          }
        }}
      />`}
      ${appDialog &&
      html`<${AppSettingsDialog}
        meta=${appDialog}
        overrides=${apps[appDialog.key] || {}}
        onControls=${() => setAppControlsKey(appDialog.key)}
        onCancel=${() => setAppDialog(null)}
        onSave=${(next) => {
          setApps((current) => {
            const copy = { ...current };
            if (next) copy[appDialog.key] = { ...(copy[appDialog.key] || {}), ...next };
            else delete copy[appDialog.key];
            return copy;
          });
          setAppDialog(null);
        }}
      />`}
      ${appControlsKey &&
      html`<${ControlsDialog}
        settings=${{
          ...settings,
          keymap: normalizeKeymap((apps[appControlsKey] || {}).keymap || settings.keymap),
          padMap: normalizePadMap((apps[appControlsKey] || {}).padMap || settings.padMap),
          padPos: normalizePadPos((apps[appControlsKey] || {}).padPos || settings.padPos),
        }}
        onChange=${(next) =>
          setApps((current) => {
            const prev = current[appControlsKey] || {};
            return {
              ...current,
              [appControlsKey]: {
                ...prev,
                keymap: next.keymap,
                padMap: next.padMap,
                padPos: next.padPos,
              },
            };
          })}
        onInherit=${() =>
          setApps((current) => {
            const prev = current[appControlsKey] || {};
            const { keymap, padMap, padPos, ...rest } = prev;
            const copy = { ...current };
            if (Object.keys(rest).length > 0) copy[appControlsKey] = rest;
            else delete copy[appControlsKey];
            return copy;
          })}
        onClose=${() => setAppControlsKey(null)}
      />`}
      ${manage &&
      html`<${ManageDialog}
        meta=${manage}
        onInspect=${engine.saveDetailsOf}
        onClose=${() => setManage(null)}
        onDownload=${async () => {
          const target = manage;
          try {
            await engine.downloadSavesOf(target.key, target.module);
            setManage(null);
          } catch (error) { alert(errorText(error)); }
        }}
        onImportSaves=${async (file) => {
          const target = manage;
          try {
            if (file.size > MAX_ARCHIVE_BYTES) throw new Error("tooBig");
            const data = new Uint8Array(await file.arrayBuffer());
            const entries = await readZip(data);
            if (entries.length === 0) throw new Error("emptyZip");
            await engine.mutatePack(target.key, () => persistSaves(target.key, entries));
            setManage(null);
            setStatus(T("saves.imported"));
            refresh();
          } catch (error) {
            const code = (error && error.message) || String(error);
            const key = `saves.${code}`;
            const text = T(key) === key ? errorText(error) : T(key);
            alert(T("saves.importFailed", { msg: text }));
          }
        }}
        onDeleteSaves=${async () => {
          const target = manage;
          if (!confirm(T("confirm.deleteSaves", { module: target.module }))) return;
          try {
            await engine.deleteSaves(target.key);
            setManage(null);
            refresh();
          } catch (error) { alert(errorText(error)); }
        }}
        onDeleteGame=${async () => {
          const target = manage;
          if (!confirm(T("confirm.deleteGame", { module: target.module }))) return;
          try {
            await engine.forgetPack(target);
            setManage(null);
            refresh();
          } catch (error) { alert(errorText(error)); }
        }}
      />`}
      ${reading &&
      html`<div class="overlay">
        <div class="modal" role="dialog" aria-modal="true">
          <h2>${T("import.readingTitle")}</h2>
          <p>${T("import.reading", { done: reading.done, total: reading.total })}</p>
          <div class="progress" aria-hidden="true">
            <span
              style=${{ width: `${reading.total ? Math.round((reading.done / reading.total) * 100) : 0}%` }}
            ></span>
          </div>
          <div class="buttons">
            <button onClick=${cancelImport}>${T("import.cancel")}</button>
          </div>
        </div>
      </div>`}
      ${!fullscreen && saveRecovery && html`<${SaveRecoveryDialog} onRetry=${engine.persistNow} onExport=${engine.exportCurrentSaves} message=${saveRecovery} onClose=${() => setSaveRecovery(null)} />`}
      ${updateReady &&
      html`<${UpdateToast} onActivate=${activateUpdate} />`}
      ${noticeOpen && release.notice && html`<${ReleaseNotice} notice=${release.notice} enabled=${!release.next?.disabled} onEnabled=${setNoticeEnabled} preferenceError=${noticePreferenceError} onClose=${() => setNoticeOpen(false)} />`}
    <//>
  `;
}

if (import.meta.env.PROD) updateClient.start();

render(html`<${App} />`, document.getElementById("app"));
