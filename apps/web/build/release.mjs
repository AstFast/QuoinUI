import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createHash, randomUUID } from "node:crypto";
import path from "node:path";
import { latestWasmInput } from "./inputs.mjs";

export function releaseBundle(root) {
  let release = "dev";
  let wasm = "dev";
  let building = false;
  const stampProtocol = (source) => source
    .replace('export const BUILD = "dev";', `export const BUILD = ${JSON.stringify(release)};`)
    .replace('export const WASM_BUILD = "dev";', `export const WASM_BUILD = ${JSON.stringify(wasm)};`);
  return {
    name: "quoin-release-bundle",
    enforce: "pre",
    // Vite normally forbids importing public JavaScript. Resolve the shared contract as a
    // virtual module for the page, while native workers receive the identically stamped copy.
    resolveId(source) {
      if (source.endsWith("/public/protocol.js")) return "\0quoin-protocol";
    },
    load(id) {
      if (id === "\0quoin-protocol") return stampProtocol(readFileSync(path.join(root, "public/protocol.js"), "utf8"));
    },
    configResolved(config) {
      building = config.command === "build";
      if (!building) return;
      const wasmDir = path.resolve(root, "../../out/web-wasm");
      const stampPath = path.join(wasmDir, "build-stamp.json");
      if (!existsSync(stampPath)) throw new Error("Build wasm first with npm run wasm, or use npm run build.");
      const stamp = JSON.parse(readFileSync(stampPath, "utf8"));
      if (typeof stamp.id !== "string" || !Number.isFinite(stamp.completedAt) || stamp.completedAt < latestWasmInput(root)) throw new Error("Wasm sources changed; run npm run build to rebuild the complete release.");
      wasm = stamp.id;
      release = randomUUID();
    },
    transform(source, id) {
      if (id.replaceAll("\\", "/").endsWith("/public/protocol.js")) return stampProtocol(source);
    },
    closeBundle() {
      if (!building) return;
      const dist = path.resolve(root, "../../out/web");
      const wasmDir = path.join(dist, "wasm");
      mkdirSync(wasmDir, { recursive: true });
      cpSync(path.resolve(root, "../../out/web-wasm"), wasmDir, { recursive: true });
      writeFileSync(path.join(dist, "protocol.js"), stampProtocol(readFileSync(path.join(root, "public/protocol.js"), "utf8")));
      const assets = [];
      const collect = (dir, prefix = "") => {
        for (const entry of readdirSync(dir, { withFileTypes: true })) {
          if (entry.name.startsWith(".")) continue;
          const relative = prefix + entry.name;
          const file = path.join(dir, entry.name);
          if (entry.isDirectory()) collect(file, relative + "/");
          else if (entry.isFile() && !relative.endsWith(".map") && !relative.endsWith(".d.ts") && !["sw.js", "release.json", "wasm/build-stamp.json"].includes(relative)) {
            assets.push({ url: "./" + relative, integrity: "sha256-" + createHash("sha256").update(readFileSync(file)).digest("base64") });
          }
        }
      };
      collect(dist);
      assets.sort((a, b) => a.url.localeCompare(b.url));
      const sw = readFileSync(path.join(root, "public/sw.js"), "utf8")
        .replace('const VERSION = "dev";', `const VERSION = ${JSON.stringify(release)};`)
        .replace("const CORE = [];", "const CORE = " + JSON.stringify(assets) + ";");
      writeFileSync(path.join(dist, "sw.js"), sw);
      writeFileSync(path.join(dist, "release.json"), JSON.stringify({ build: release, wasm, assets }, null, 2) + "\n");
    },
  };
}
