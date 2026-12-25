// These explicit save suffixes are initial progress files, not arbitrary .dat resources.
export const isInitialSave = (name) => /\.(save|sav|srm)$/i.test(name);
export function mergeInitialSaves(files, saved) {
  const merged = new Map(files.filter(([name]) => isInitialSave(name)));
  for (const [name, bytes] of saved) merged.set(name, bytes);
  return [...merged];
}
