export function formatError(error, T) {
  const raw = error && error.message ? error.message : String(error);
  const key = `error.${raw}`;
  const text = T(key);
  if (text !== key) return text;
  let match = /(.+?) is not in the imported set$/.exec(raw);
  if (match) return T("error.moduleMissing", { name: match[1] });
  match = /unknown platform "([^"]+)"; known: (.+)$/.exec(raw);
  if (match) return T("error.unknownPlatform", { name: match[1], known: match[2] });
  match = /unknown carrier "([^"]+)"; known: (.+)$/.exec(raw);
  if (match) return T("error.unknownCarrier", { name: match[1], known: match[2] });
  if (/^the module built no applet/.test(raw) || /^the module claims none/.test(raw)) {
    return T("error.noApplet", { detail: raw });
  }
  if (raw.startsWith("guest fault:")) {
    return T("error.guestFault", { detail: raw.slice("guest fault:".length).trim() });
  }
  return raw;
}

