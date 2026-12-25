import { existsSync, readdirSync, statSync } from "node:fs";
import path from "node:path";

// Include core and backend sources, not build products, so a UI-only build cannot reuse stale wasm.
export function latestWasmInput(root) {
  let latest = 0;
  const visit = (dir) => {
    for (const item of readdirSync(dir, { withFileTypes: true })) {
      if (["target", ".git", "node_modules", "dist"].includes(item.name)) continue;
      const file = path.join(dir, item.name);
      if (item.isDirectory()) visit(file);
      else if (item.isFile() && (/\.(rs|bbf)$/.test(item.name) || ["Cargo.toml", "Cargo.lock"].includes(item.name))) latest = Math.max(latest, statSync(file).mtimeMs);
    }
  };
  visit(path.resolve(root, "../../../QuoinHLE"));
  const fontProvider = path.resolve(root, "../../crates/fonts");
  if (existsSync(fontProvider)) visit(fontProvider);
  const regionalFonts = path.resolve(root, "../../assets/fonts/quoin");
  if (existsSync(regionalFonts)) visit(regionalFonts);
  for (const name of ["entry.rs", "wasm_jit.rs", "Cargo.toml", "Cargo.lock"]) latest = Math.max(latest, statSync(path.join(root, name)).mtimeMs);
  return latest;
}
