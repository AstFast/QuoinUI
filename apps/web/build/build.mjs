import { spawnSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = fileURLToPath(new URL("../", import.meta.url));
process.chdir(root);
const wasmOnly = process.argv.includes("--wasm-only");
const uiOnly = process.argv.includes("--ui-only");
const debug = process.argv.includes("--debug");
function run(command, args, env = process.env) {
  const result = spawnSync(command, args, { cwd: root, env, stdio: "inherit", windowsHide: true });
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status ?? 1);
}
if (!wasmOnly) {
  run(process.execPath, ["../../tools/check-release-notice.mjs"]);
  run(process.execPath, ["node_modules/typescript/bin/tsc", "--noEmit"]);
  run(process.execPath, ["build/check-modules.mjs"]);
}
if (!uiOnly) {
  const id = randomUUID();
  run(process.platform === "win32" ? "wasm-pack.exe" : "wasm-pack", ["build", ...(debug ? ["--dev"] : []), "--target", "web", "--out-dir", "../../out/web-wasm", "--out-name", "quoin_web", "--mode", "no-install", "--no-opt", "--", "--locked"], { ...process.env, QUOIN_WEB_BUILD: id });
  mkdirSync("../../out/web-wasm", { recursive: true });
  writeFileSync("../../out/web-wasm/build-stamp.json", JSON.stringify({ id, completedAt: Date.now() }) + "\n");
}
if (!wasmOnly) run(process.execPath, [path.join(root, "node_modules/vite/bin/vite.js"), "build"]);
