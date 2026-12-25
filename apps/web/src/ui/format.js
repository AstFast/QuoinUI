const dates = new Map();
export function formatBytes(bytes, T) {
  if (!bytes) return T("card.noSaves");
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KiB`;
  return `${(bytes / 1024 / 1024).toFixed(2)} MiB`;
}
export function formatWhen(at, T) {
  if (!at) return T("card.never");
  const lang = T.lang;
  if (!dates.has(lang)) dates.set(lang, new Intl.DateTimeFormat(lang, { dateStyle: "medium", timeStyle: "short" }));
  return dates.get(lang).format(new Date(at));
}
