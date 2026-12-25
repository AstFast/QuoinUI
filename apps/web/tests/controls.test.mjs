import assert from "node:assert/strict";
import test from "node:test";
import {
  PAD_MAP_VERSION,
  defaultKeymap,
  defaultPadMap,
  formatBinding,
  keyLookup,
  modifierNames,
  normalizeKeymap,
  normalizePadMap,
  resolveKey,
  upgradeLegacyPadMap,
} from "../src/controls.js";

test("keyboard lookup covers case, IME layouts, numpad and shifted symbols", () => {
  const lookup = keyLookup(defaultKeymap());
  const at = (event) => resolveKey(lookup, event);
  assert.equal(at({ key: "w", code: "KeyW" }), 0xe031);
  assert.equal(at({ key: "W", code: "KeyW" }), 0xe031);
  assert.equal(at({ key: "ц", code: "KeyW" }), 0xe031);
  assert.equal(at({ key: "Process", code: "KeyA" }), null);
  assert.equal(at({ key: " ", code: "Space" }), 0xe035);
  assert.equal(at({ key: "Enter", code: "NumpadEnter" }), 0xe035);
  assert.equal(at({ key: "1", code: "Numpad1" }), 0xe022);
  assert.equal(at({ key: "End", code: "Numpad1" }), 0xe022);
  assert.equal(at({ key: "#", code: "Digit3", shiftKey: true }), 0xe02c);
  assert.equal(at({ key: "*", code: "Digit8", shiftKey: true }), 0xe02b);
  assert.equal(at({ key: "F1", code: "F1" }), 0xe036);
  assert.equal(at({ key: "F2", code: "F2" }), 0xe037);
  assert.equal(at({ key: "Backspace", code: "Backspace" }), 0xe030);
  assert.equal(at({ key: "Escape", code: "Escape" }), 0xe030);
  assert.equal(at({ key: "ArrowUp", code: "ArrowUp" }), 0xe031);
  assert.equal(at({ key: "q", code: "KeyQ" }), null);
});

test("an unbound shifted symbol does not fall through to its digit action", () => {
  const keymap = normalizeKeymap(defaultKeymap());
  keymap.pound = [];
  keymap.n3 = ["3"];
  assert.equal(resolveKey(keyLookup(keymap), { key: "#", code: "Digit3", shiftKey: true }), null);
});

test("stored code names and prototype names are handled", () => {
  assert.equal(
    resolveKey(keyLookup({ up: ["W"], down: ["KeyS"] }), { key: "w", code: "KeyW" }),
    0xe031,
  );
  assert.equal(
    resolveKey(keyLookup({ up: ["W"], down: ["KeyS"] }), { key: "ы", code: "KeyS" }),
    0xe032,
  );
  const lookup = keyLookup({ up: ["w"] });
  assert.equal(resolveKey(lookup, { key: "constructor", code: "" }), null);
});

test("legacy pad codes migrate once and invalid codes fall back", () => {
  const legacy = {
    up: 0xe031,
    down: 0xe032,
    left: 0xe033,
    right: 0xe034,
    back: 0xe02e,
    soft1: 0xe022,
    soft2: 0xe023,
    ok: 0xe035,
  };
  const fixed = normalizePadMap(upgradeLegacyPadMap(legacy));
  assert.equal(PAD_MAP_VERSION, 2);
  assert.equal(fixed.back, 0xe030);
  assert.equal(fixed.soft1, 0xe036);
  assert.equal(fixed.soft2, 0xe037);
  assert.equal(fixed.up, 0xe031);
  assert.equal(normalizePadMap({ ...legacy, back: 0xe02e }).back, 0xe030);
  assert.equal(normalizePadMap({ up: 0xdead }).up, 0xe031);
  // Once the version is recorded, a deliberate mapping to a digit code is kept.
  assert.equal(normalizePadMap({ soft1: 0xe022 }).soft1, 0xe022);
});

test("chords match their modifiers and never fall back to plain bindings", () => {
  const map = normalizeKeymap({
    up: ["Ctrl+k"],
    down: ["Shift+k"],
    left: ["w"],
  });
  assert.deepEqual(map.up, ["Ctrl+k"]);
  const lookup = keyLookup(map);
  assert.equal(resolveKey(lookup, { key: "k", code: "KeyK", ctrlKey: true }), 0xe031);
  assert.equal(resolveKey(lookup, { key: "K", code: "KeyK", ctrlKey: true, shiftKey: true }), null);
  assert.equal(resolveKey(lookup, { key: "K", code: "KeyK", shiftKey: true }), 0xe032);
  assert.equal(resolveKey(lookup, { key: "k", code: "KeyK" }), null);
  // A Ctrl combination must not become the plain "w" action.
  assert.equal(resolveKey(lookup, { key: "w", code: "KeyW", ctrlKey: true }), null);
  assert.equal(resolveKey(lookup, { key: "w", code: "KeyW" }), 0xe033);
});

test("binding strings are canonical and modifier names are ordered", () => {
  assert.equal(formatBinding(["Shift", "Ctrl"], "k"), "Ctrl+Shift+k");
  assert.deepEqual(modifierNames({ ctrlKey: true, shiftKey: true }), ["Ctrl", "Shift"]);
  const map = normalizeKeymap({ up: ["Shift+Ctrl+K"], down: ["Alt+Enter"] });
  assert.deepEqual(map.up, ["Ctrl+Shift+K"]);
  assert.equal(
    resolveKey(keyLookup(map), { key: "K", code: "KeyK", ctrlKey: true, shiftKey: true }),
    0xe031,
  );
  assert.equal(
    resolveKey(keyLookup(map), { key: "Enter", code: "NumpadEnter", altKey: true }),
    0xe032,
  );
});

test("layout keys stay logical and only non-ASCII layouts use the physical fallback", () => {
  const lookup = keyLookup(defaultKeymap());
  // AZERTY: KeyW types "z" and KeyZ types "w"; only the key labelled W may trigger "up".
  assert.equal(resolveKey(lookup, { key: "z", code: "KeyW" }), null);
  assert.equal(resolveKey(lookup, { key: "w", code: "KeyZ" }), 0xe031);
  // Russian layout: the non-ASCII character falls back to the physical KeyW binding.
  assert.equal(resolveKey(lookup, { key: "ц", code: "KeyW" }), 0xe031);
  // Dead/Process keys are not a mistake to correct into a game action.
  assert.equal(resolveKey(lookup, { key: "Dead", code: "KeyW" }), null);
  assert.equal(resolveKey(lookup, { key: "Process", code: "KeyW" }), null);
});

test("AltGr symbols and physical bindings resolve explicitly", () => {
  const altGraph = (event) => ({
    getModifierState: (name) => name === "AltGraph",
    ...event,
  });
  const lookup = keyLookup(defaultKeymap());
  assert.equal(
    resolveKey(lookup, altGraph({ key: "#", code: "Digit3", ctrlKey: true, altKey: true })),
    0xe02c,
  );
  assert.deepEqual(
    modifierNames(altGraph({ ctrlKey: true, altKey: true, shiftKey: false })),
    [],
  );
  const physical = keyLookup({ up: ["code:KeyW"], down: ["Ctrl+code:KeyS"] });
  assert.equal(resolveKey(physical, { key: "z", code: "KeyW" }), 0xe031);
  assert.equal(resolveKey(physical, { key: "w", code: "KeyZ" }), null);
  assert.equal(resolveKey(physical, { key: "ы", code: "KeyS", ctrlKey: true }), 0xe032);
  // Meta is not forwarded by the core and must not turn into a plain binding.
  assert.equal(resolveKey(lookup, { key: "w", code: "KeyW", metaKey: true }), null);
});

test("chord parsing keeps a literal plus key and rejects Meta chords", () => {
  const map = normalizeKeymap({ up: ["Ctrl++", "Meta+k"] });
  assert.deepEqual(map.up, ["Ctrl++"]);
  const lookup = keyLookup(map);
  assert.equal(resolveKey(lookup, { key: "+", code: "Equal", ctrlKey: true }), 0xe031);
  assert.equal(resolveKey(lookup, { key: "+", code: "Equal" }), null);
});

test("numeric keypad slots are part of padMap and remappable", () => {
  const defaults = defaultPadMap();
  assert.equal(defaults.n1, 0xe022);
  assert.equal(defaults.star, 0xe02b);
  assert.equal(normalizePadMap({ n1: 0xe036 }).n1, 0xe036);
  assert.equal(normalizePadMap({ n1: 0xe036 }).n2, 0xe023);
});
