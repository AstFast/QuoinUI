import { useEffect } from "preact/hooks";

let nextDialog = 0;
const focusable = "button:not(:disabled),input:not(:disabled),select:not(:disabled),textarea:not(:disabled),a[href],summary,[tabindex]:not([tabindex='-1'])";

// Keep keyboard navigation inside the visible dialog and return it to the invoking control.
export function useDialogFocus(key) {
  useEffect(() => {
    if (!key) return;
    const previous = document.activeElement;
    let dialog;
    const frame = requestAnimationFrame(() => {
      dialog = Array.from(document.querySelectorAll("[role='dialog']")).filter((node) => node.getClientRects().length).at(-1);
      if (!dialog) return;
      const heading = dialog.querySelector("h2");
      if (heading && !dialog.hasAttribute("aria-labelledby")) {
        if (!heading.id) heading.id = `quoin-dialog-${++nextDialog}`;
        dialog.setAttribute("aria-labelledby", heading.id);
      }
      const first = Array.from(dialog.querySelectorAll(focusable)).find((node) => node.getClientRects().length);
      if (first) first.focus();
      else { dialog.tabIndex = -1; dialog.focus(); }
    });
    const trap = (event) => {
      if (event.key !== "Tab" || event.defaultPrevented || !dialog?.isConnected) return;
      const nodes = Array.from(dialog.querySelectorAll(focusable)).filter((node) => node.getClientRects().length && node.tabIndex >= 0);
      if (!nodes.length) { event.preventDefault(); dialog.focus(); return; }
      const first = nodes[0];
      const last = nodes.at(-1);
      if (event.shiftKey && (document.activeElement === first || !dialog.contains(document.activeElement))) {
        event.preventDefault(); last.focus();
      } else if (!event.shiftKey && (document.activeElement === last || !dialog.contains(document.activeElement))) {
        event.preventDefault(); first.focus();
      }
    };
    document.addEventListener("keydown", trap);
    return () => {
      cancelAnimationFrame(frame);
      document.removeEventListener("keydown", trap);
      if (previous?.isConnected && previous.getClientRects().length) previous.focus({ preventScroll: true });
    };
  }, [key]);
}
