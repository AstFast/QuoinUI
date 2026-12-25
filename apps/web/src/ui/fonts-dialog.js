import { useCallback, useEffect, useRef, useState } from "preact/hooks";
import { html, useT } from "./runtime.js";
import { formatError } from "./messages.js";
const SLOT_NAMES = { 0x8000: "normal", 0x8001: "bold", 0x8002: "large" };
const FONT_SLOTS = { normal: 0x8000, bold: 0x8001, large: 0x8002 };
const MAX_FONT_BYTES = 32 * 1024 * 1024;

// What a stored face is: every accepted face ends up as BBF, either imported verbatim (native)
// or produced from a TrueType family face by the rasterizer.
function fontBadge(entry) {
  const bytes = entry.bytes;
  if (bytes && bytes[0] === 0x42 && bytes[1] === 0x46) return `BBF v${bytes[2]}`;
  return "BBF";
}

function isBbf(bytes) {
  return bytes && bytes.length >= 20 && bytes[0] === 0x42 && bytes[1] === 0x46;
}

export function FontsDialog({ onClose, library, client }) {
  const { allFonts, putFont, deleteFont } = library;
  const fontCall = (...args) => client.call(...args);
  const T = useT();
  const [fonts, setFonts] = useState([]);
  const [busy, setBusy] = useState("");
  const [slots, setSlots] = useState({ normal: true, bold: false, large: true });
  const [sizes, setSizes] = useState({ normal: 16, bold: 16, large: 32 });
  const fileRef = useRef(null);

  const refresh = useCallback(async () => setFonts(await allFonts()), []);

  useEffect(() => {
    refresh();
  }, [refresh]);

  const onFile = async (event) => {
    const file = (event.target.files || [])[0];
    event.target.value = "";
    if (!file) return;
    try {
      setBusy(T("fonts.loading"));
      if (file.size > MAX_FONT_BYTES) throw new Error(T("fonts.tooBig"));
      const data = new Uint8Array(await file.arrayBuffer());
      if (data.length > MAX_FONT_BYTES) throw new Error(T("fonts.tooBig"));
      const chosen = ["normal", "bold", "large"].filter((name) => slots[name]);
      if (chosen.length === 0) throw new Error(T("fonts.noSlots"));
      if (isBbf(data)) {
        // Native BBF wins over every rasterizable source: the guest reads it as-is, so the bytes
        // go into the store verbatim. Parsing it first both validates the container and tells us
        // the cell height the list shows.
        const { info } = await fontCall("inspect", { bytes: data.slice() });
        for (const name of chosen) {
          await putFont({
            slot: FONT_SLOTS[name],
            name: file.name,
            size: info.height,
            format: "bbf",
            version: info.version,
            bytes: data.slice(),
            updated: Date.now(),
          });
        }
      } else {
        const jobs = chosen.map((name) => {
          const wanted = Math.round(Number(sizes[name]));
          const size = Number.isFinite(wanted)
            ? Math.min(64, Math.max(8, wanted))
            : (name === "large" ? 32 : 16);
          return { name, size };
        });
        setBusy(T("fonts.rasterizing", {
          name: chosen.join("/"),
          size: jobs.map((job) => job.size).join("/"),
        }));
        const { results } = await fontCall("rasterize", { bytes: data, jobs });
        for (const result of results) {
          await putFont({
            slot: FONT_SLOTS[result.name],
            name: file.name,
            size: result.size,
            format: "ttf",
            bytes: result.bytes,
            updated: Date.now(),
          });
        }
      }
      await refresh();
    } catch (error) {
      alert(T("fonts.failed", { msg: formatError(error, T) }));
    } finally {
      setBusy("");
    }
  };

  return html`
    <div class="overlay" onClick=${(event) => event.target === event.currentTarget && onClose()}>
      <div class="modal" role="dialog" aria-modal="true" style="width:min(520px, 94vw);max-height:88vh;overflow:auto">
        <h2>${T("fonts.title")}</h2>
        <p class="hint">${T("fonts.hint")}</p>
        <div class="control-row"><span><strong>Quoin Regional</strong> · EN / ZH / JA / KO · BBF v2 · 12 / 16 / 24 / 32 px<br /><span class="hint">${T("fonts.builtin")}</span></span><a class="tag" href="./licenses/Quoin-Regional-OFL.txt" target="_blank" rel="noopener">SIL OFL 1.1</a></div>
        ${fonts.length === 0
          ? html`<p class="empty">${T("fonts.noOverrides")}</p>`
          : fonts.map(
              (font) => html`<div class="control-row">
                <span>
                  ${T(`fonts.slot.${SLOT_NAMES[font.slot] || "normal"}`)} · ${font.name} · ${font.size}px ·
                  ${Math.round(font.bytes.length / 1024)} KiB
                  <span class="tag">${fontBadge(font)}</span>
                </span>
                <button
                  class="danger"
                  onClick=${async () => {
                    await deleteFont(font.slot);
                    await refresh();
                  }}
                >
                  ${T("fonts.remove")}
                </button>
              </div>`,
            )}
        <div class="control-row">
          <span>${T("fonts.useFor")}</span>
          <span>
            ${["normal", "bold", "large"].map(
              (name) => html`<label style="display:inline-flex;align-items:center;gap:0.3rem;margin-left:0.6rem">
                <input
                  type="checkbox"
                  checked=${slots[name]}
                  onChange=${(event) => setSlots({ ...slots, [name]: event.target.checked })}
                />${T(`fonts.slot.${name}`)}</label>`,
            )}
          </span>
        </div>
        <div class="control-row">
          <span>${T("fonts.sizes")}</span>
          <span>
            ${["normal", "bold", "large"].map(
              (name) => html`<label style="display:inline-flex;align-items:center;gap:0.25rem;margin-left:0.5rem">
                <input
                  type="number"
                  min="8"
                  max="64"
                  style="width:3.4rem"
                  value=${sizes[name]}
                  onInput=${(event) => setSizes({ ...sizes, [name]: event.target.value })}
                />
                ${T(`fonts.slot.${name}`)}</label>`,
            )}
          </span>
        </div>
        <input
          ref=${fileRef}
          type="file"
          accept=".bbf,.ttf,.otf,.ttc,font/ttf,font/otf"
          style="display:none"
          onChange=${onFile}
        />
        <div class="buttons" style="display:flex;justify-content:space-between;margin-top:0.8rem">
          <button disabled=${!!busy} onClick=${() => fileRef.current && fileRef.current.click()}>
            ${busy || T("fonts.import")}
          </button>
          <button onClick=${onClose}>${T("fonts.done")}</button>
        </div>
      </div>
    </div>
  `;
}

