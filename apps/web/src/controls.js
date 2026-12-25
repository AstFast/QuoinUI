// Input actions the page sends to the guest, and their defaults.
//
// An action is one guest key code plus the keyboard keys that stand for it. Codes are the
// platform's `AVK_*` values from the ABI table (AVK_CLR, AVK_SOFT1, AVK_1..AVK_9, AVK_STAR,
// AVK_POUND). The on-screen keypad has a fixed shape, but its core buttons emit whichever guest
// key the player picks. The tables live in the settings object (`keymap`, `padMap`, `padPos`);
// the normalisers keep an older or hand-edited settings blob from missing a slot the page later
// reads.

export const ACTIONS = [
  { id: "up", label: "Up", code: 0xe031, keys: ["ArrowUp", "w"], core: true },
  { id: "down", label: "Down", code: 0xe032, keys: ["ArrowDown", "s"], core: true },
  { id: "left", label: "Left", code: 0xe033, keys: ["ArrowLeft", "a"], core: true },
  { id: "right", label: "Right", code: 0xe034, keys: ["ArrowRight", "d"], core: true },
  { id: "ok", label: "OK / Select", code: 0xe035, keys: ["Enter", " "], core: true },
  { id: "back", label: "Clear / Back", code: 0xe030, keys: ["Escape", "Backspace"], core: true },
  { id: "soft1", label: "Soft key 1", code: 0xe036, keys: ["F1"], core: true },
  { id: "soft2", label: "Soft key 2", code: 0xe037, keys: ["F2"], core: true },
  { id: "n0", label: "0", code: 0xe021, keys: ["0"] },
  { id: "n1", label: "1", code: 0xe022, keys: ["1"] },
  { id: "n2", label: "2", code: 0xe023, keys: ["2"] },
  { id: "n3", label: "3", code: 0xe024, keys: ["3"] },
  { id: "n4", label: "4", code: 0xe025, keys: ["4"] },
  { id: "n5", label: "5", code: 0xe026, keys: ["5"] },
  { id: "n6", label: "6", code: 0xe027, keys: ["6"] },
  { id: "n7", label: "7", code: 0xe028, keys: ["7"] },
  { id: "n8", label: "8", code: 0xe029, keys: ["8"] },
  { id: "n9", label: "9", code: 0xe02a, keys: ["9"] },
  { id: "star", label: "*", code: 0xe02b, keys: ["*"] },
  { id: "pound", label: "#", code: 0xe02c, keys: ["#"] },
];

/** The buttons on the on-screen keypad's core half; the numeric keypad keys are fixed. */
export const PAD_SLOTS = [
  { id: "up", label: "D-pad ▲" },
  { id: "down", label: "D-pad ▼" },
  { id: "left", label: "D-pad ◀" },
  { id: "right", label: "D-pad ▶" },
  { id: "back", label: "B / clear" },
  { id: "soft1", label: "1 / soft key 1" },
  { id: "soft2", label: "2 / soft key 2" },
  { id: "ok", label: "OK / select" },
];

/** The numeric keypad, in phone order: 1-9, *, 0, #. */
export const NUMPAD_SLOTS = [
  { id: "n1", label: "1" },
  { id: "n2", label: "2" },
  { id: "n3", label: "3" },
  { id: "n4", label: "4" },
  { id: "n5", label: "5" },
  { id: "n6", label: "6" },
  { id: "n7", label: "7" },
  { id: "n8", label: "8" },
  { id: "n9", label: "9" },
  { id: "star", label: "*" },
  { id: "n0", label: "0" },
  { id: "pound", label: "#" },
];

export function defaultKeymap() {
  return Object.fromEntries(ACTIONS.map((action) => [action.id, [...action.keys]]));
}

export function defaultPadMap() {
  return Object.fromEntries(ACTIONS.map((action) => [action.id, action.code]));
}

/** Fractions of the stage: dpad insets from the left edge, actions from the right, both from the bottom. */
export function defaultPadPos() {
  return { dpad: { x: 0.02, y: 0.02 }, actions: { x: 0.02, y: 0.02 } };
}

// A binding is a plain key name ("w", "ArrowUp", "#") or a chord with Ctrl/Alt/Shift/Meta in
// canonical order ("Ctrl+Shift+k"). The stored order is canonical so a hand-edited map and the
// recorder produce the same string for the same physical chord.
export const MODIFIER_ORDER = ["Ctrl", "Alt", "Shift"];

const MODIFIER_LOOKUP = {
  ctrl: "Ctrl",
  control: "Ctrl",
  alt: "Alt",
  option: "Alt",
  shift: "Shift",
};

export function isAltGraph(event) {
  if (!event || typeof event.getModifierState !== "function") return false;
  try {
    return event.getModifierState("AltGraph");
  } catch {
    return false;
  }
}

export function modifierNames(event) {
  const out = [];
  const altGraph = isAltGraph(event);
  if (event && event.ctrlKey && !altGraph) out.push("Ctrl");
  if (event && event.altKey && !altGraph) out.push("Alt");
  if (event && event.shiftKey) out.push("Shift");
  return out;
}

export function formatBinding(modifiers, key) {
  const ordered = [...new Set(modifiers || [])].sort(
    (a, b) => MODIFIER_ORDER.indexOf(a) - MODIFIER_ORDER.indexOf(b),
  );
  return ordered.length ? `${ordered.join("+")}+${key}` : key;
}

function parseBinding(binding) {
  const parts = String(binding).split("+");
  if (parts.length < 2) return { mods: [], key: binding };
  const mods = [];
  let at = 0;
  while (at < parts.length - 1) {
    const name = MODIFIER_LOOKUP[parts[at].toLowerCase()];
    if (!name) break;
    if (!mods.includes(name)) mods.push(name);
    at += 1;
  }
  if (at === 0) return { mods: [], key: binding };
  const key = parts.slice(at).join("+");
  if (!key) return { mods: [], key: binding };
  mods.sort((a, b) => MODIFIER_ORDER.indexOf(a) - MODIFIER_ORDER.indexOf(b));
  return { mods, key };
}

function canonicalBinding(binding) {
  const parsed = parseBinding(binding);
  return parsed.mods.length ? formatBinding(parsed.mods, parsed.key) : binding;
}

// Settings saved before the number keys existed bound the soft keys to "1"/"2"; those keys now
// belong to the keypad digits. Move such a stored pair to the soft keys' new defaults once.
const LEGACY_SOFT_KEYS = { soft1: ["1"], soft2: ["2"] };

export function normalizeKeymap(keymap) {
  const out = defaultKeymap();
  if (!keymap || typeof keymap !== "object") return out;
  const legacy = !("n1" in keymap);
  for (const action of ACTIONS) {
    const keys = keymap[action.id];
    if (Array.isArray(keys)) {
      out[action.id] = keys
        .filter((key) => typeof key === "string" && key.length > 0)
        .filter((key) => {
          const parts = key.split("+");
          return !parts
            .slice(0, -1)
            .some((part) => ["meta", "cmd", "command", "super"].includes(part.toLowerCase()));
        })
        .map(canonicalBinding);
    }
  }
  if (legacy) {
    for (const [id, old] of Object.entries(LEGACY_SOFT_KEYS)) {
      const stored = out[id];
      if (stored.length === old.length && stored.every((key, at) => key === old[at])) {
        out[id] = [...ACTIONS.find((action) => action.id === id).keys];
      }
    }
  }
  return out;
}

export function normalizePadMap(padMap) {
  const out = defaultPadMap();
  if (!padMap || typeof padMap !== "object") return out;
  const known = new Set(ACTIONS.map((action) => action.code));
  for (const slot of [...PAD_SLOTS, ...NUMPAD_SLOTS]) {
    const code = Number(padMap[slot.id]);
    if (known.has(code)) out[slot.id] = code;
  }
  return out;
}

// Before the digit actions existed the pad stored the old AVK codes for the non-dpad slots:
// clear was AVK_END and the two soft slots were AVK_1/AVK_2. Those numbers are still positive (and
// two of them are valid digit codes), so the normaliser above would keep sending the wrong guest
// key forever. `padMapVersion` makes this a one-time migration for blobs written before it.
export const PAD_MAP_VERSION = 2;

export function upgradeLegacyPadMap(padMap) {
  if (!padMap || typeof padMap !== "object") return padMap;
  const out = { ...padMap };
  if (Number(out.back) === 0xe02e) out.back = 0xe030;
  if (Number(out.soft1) === 0xe022) out.soft1 = 0xe036;
  if (Number(out.soft2) === 0xe023) out.soft2 = 0xe037;
  return out;
}

export function normalizePadPos(padPos) {
  const out = defaultPadPos();
  for (const slot of ["dpad", "actions"]) {
    const pos = padPos && padPos[slot];
    if (!pos) continue;
    const x = Number(pos.x);
    const y = Number(pos.y);
    if (Number.isFinite(x) && Number.isFinite(y)) {
      out[slot] = {
        x: Math.min(0.9, Math.max(0, x)),
        y: Math.min(0.9, Math.max(0, y)),
      };
    }
  }
  return out;
}

/** Logical names a stored binding can be reached by through `event.key`. */
function logicalAliases(key) {
  const out = [];
  if (/^[a-z]$/i.test(key)) out.push(key.toLowerCase(), key);
  else out.push(key);
  if (key === " " && !out.includes("Spacebar")) out.push("Spacebar");
  return [...new Set(out)];
}

/** Physical names a logical binding can fall back to on a non-Latin layout. */
function fallbackCodeAliases(key) {
  if (/^[a-z]$/i.test(key)) return [`Key${key.toUpperCase()}`];
  // The numpad form is the useful alias: with NumLock off `event.key` is "End"/"ArrowDown",
  // while `event.code` still says which digit was pressed. Top-row digits deliberately have no
  // `DigitN` alias, so an unbound Shift+3 ("#") never falls through to the digit 3 action.
  if (/^[0-9]$/.test(key)) return [`Numpad${key}`];
  if (key === " ") return ["Space"];
  if (key === "Enter") return ["Enter", "NumpadEnter"];
  return [key];
}

function isPhysicalCodeName(key) {
  return key.startsWith("code:") || /^(Key[A-Z]|Digit[0-9]|Numpad[A-Za-z0-9]+)$/.test(key);
}

/** Build the three lookup tables a keyboard event resolves against.
 *
 * `keys` holds logical `event.key` bindings (the default), `codes` holds explicit physical
 * `event.code` bindings (`code:KeyW`, or a legacy raw `KeyW`/`Digit1` name), and `fallback`
 * holds the physical aliases of logical bindings used only for non-Latin layouts, named keys
 * such as NumLock-off numpad input, and IME-free non-ASCII layouts. Keeping them apart is what
 * stops a plain `w` binding from also claiming KeyW on AZERTY, where KeyW types `z`.
 */
export function keyLookup(keymap) {
  const lookup = {
    keys: Object.create(null),
    codes: Object.create(null),
    fallback: Object.create(null),
  };
  const map = normalizeKeymap(keymap);
  const put = (table, name, code) => {
    if (name && !(name in table)) table[name] = code;
  };
  for (const action of ACTIONS) {
    for (const binding of map[action.id] || []) {
      if (typeof binding !== "string" || binding.length === 0) continue;
      const { mods, key } = parseBinding(binding);
      const prefix = mods.length ? `${mods.join("+")}+` : "";
      if (isPhysicalCodeName(key)) {
        const codeName = key.startsWith("code:") ? key.slice(5) : key;
        if (codeName) put(lookup.codes, prefix + codeName, action.code);
        continue;
      }
      for (const alias of logicalAliases(key)) put(lookup.keys, prefix + alias, action.code);
      for (const alias of fallbackCodeAliases(key)) {
        put(lookup.fallback, prefix + alias, action.code);
      }
    }
  }
  return lookup;
}

function keyCandidates(event) {
  const out = [];
  const key = event.key;
  if (typeof key === "string" && key.length > 0) {
    out.push(key);
    if (key.length === 1) out.push(key.toLowerCase());
    if (key === "Spacebar") out.push(" ");
  }
  return out;
}

function lookupKeyCandidates(table, prefix, event) {
  if (!table) return null;
  for (const candidate of keyCandidates(event)) {
    const name = prefix + candidate;
    if (name in table) return table[name];
  }
  return null;
}

/** `event.code` is only a fallback for layouts/keys where `event.key` cannot name the key.
 * A printable ASCII character that simply is not bound must keep its logical meaning: on AZERTY
 * `{key: "z", code: "KeyW"}` is the Z key, not the W binding. */
function allowCodeFallback(event) {
  const key = event.key;
  if (typeof key !== "string" || key.length === 0) return true;
  if (key === "Dead" || key === "Process" || key === "Unidentified") return false;
  if (key.length === 1) {
    const point = key.codePointAt(0);
    return point != null && point > 0x7e;
  }
  return true;
}

/** Resolve one keyboard event to a guest code.
 *
 * Explicit physical bindings (`codes`) win; then logical `event.key` bindings. Ctrl/Alt/Meta
 * combinations never fall back to plain bindings, so an unbound Ctrl+R still reaches the browser.
 * AltGr is treated as a text modifier rather than Ctrl+Alt, so symbols such as `#` typed with
 * AltGr+3 keep their plain binding. `event.code` fallback is limited to non-Latin printable keys,
 * named keys (NumLock-off numpad) and empty `event.key`, never printable ASCII typos.
 */
export function resolveKey(lookup, event) {
  if (!lookup || !event) return null;
  if (event.metaKey) return null;
  const mods = modifierNames(event);
  const code = typeof event.code === "string" && event.code.length > 0 ? event.code : "";
  if (mods.length > 0) {
    const prefix = `${mods.join("+")}+`;
    if (code && prefix + code in lookup.codes) return lookup.codes[prefix + code];
    const chord = lookupKeyCandidates(lookup.keys, prefix, event);
    if (chord != null) return chord;
    if (code && allowCodeFallback(event) && prefix + code in lookup.fallback) {
      return lookup.fallback[prefix + code];
    }
    if (mods.some((name) => name !== "Shift")) return null;
  }
  if (code && code in lookup.codes) return lookup.codes[code];
  const plain = lookupKeyCandidates(lookup.keys, "", event);
  if (plain != null) return plain;
  if (code && allowCodeFallback(event) && code in lookup.fallback) {
    return lookup.fallback[code];
  }
  return null;
}
