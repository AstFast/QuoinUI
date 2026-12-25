// Deliberately whitelist fields: reports never serialize package bytes, saves or storage keys.
export function diagnosticReport({ version, stats, settings, library, environment, status, imports = [] }) {
  return {
    schemaVersion: 1, version, createdAt: new Date().toISOString(), status,
    environment,
    runtime: Object.fromEntries(["fps", "depthMs", "underruns", "latency", "audio", "jit", "isolated", "size"].map((key) => [key, stats[key] ?? null])),
    preferences: Object.fromEntries(["volume", "muted", "pad", "padLayout", "showPressedKeys", "integer", "hud", "sync", "jit", "lang", "fontMode"].map((key) => [key, settings[key] ?? null])),
    library: { applications: library.length, withSaves: library.filter((item) => item.saveBytes > 0).length, saveBytes: library.reduce((sum, item) => sum + (item.saveBytes || 0), 0) },
    imports: imports.map(({ status, error }) => ({ status, ...(error ? { error } : {}) })),
  };
}
