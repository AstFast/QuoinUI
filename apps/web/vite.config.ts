import { fileURLToPath } from "node:url";
import { releaseBundle } from "./build/release.mjs";
import { readFileSync } from "node:fs";
import { defineConfig, type Connect, type Plugin } from "vite";

const pkg = JSON.parse(readFileSync(new URL("./package.json", import.meta.url), "utf8"));

// The page keeps a PCM ring in a `SharedArrayBuffer`, and a browser hands one out only to a
// cross-origin isolated page. Trunk could not send headers, which is why the bundle used to be
// started behind `dev.js` and `serve.js`; the dev server and the preview server both set them
// here, so `npm run dev` and `npm run preview` are the whole answer. A static host still needs
// the same two headers, which is what `serve.js` is for.
const isolation = (): Connect.NextHandleFunction => (_req, res, next) => {
  res.setHeader("Cross-Origin-Opener-Policy", "same-origin");
  res.setHeader("Cross-Origin-Embedder-Policy", "require-corp");
  res.setHeader("Cross-Origin-Resource-Policy", "same-origin");
  next();
};

const isolated = (): Plugin => ({
  name: "quoin-cross-origin-isolation",
  configureServer(server) {
    server.middlewares.use(isolation());
  },
  configurePreviewServer(server) {
    server.middlewares.use(isolation());
  },
});

export default defineConfig({
  // `apps/web/` is the root: `index.html`, `src/` and `public/` sit here, and the wasm crate's
  // `Cargo.toml` sits beside them without Vite having to know about it.
  base: "./",
  plugins: [isolated(), releaseBundle(fileURLToPath(new URL("./", import.meta.url)))],
  // The About screen names the version the bundle was built from.
  define: { __QUOIN_VERSION__: JSON.stringify(pkg.version) },
  server: { port: 8080, host: "127.0.0.1" },
  preview: { port: 8080, host: "127.0.0.1" },
  build: {
    outDir: "../../out/web",
    emptyOutDir: true,
    // A worker and the page both import the wasm glue as an ES module, so the output has to be
    // a module-era target rather than Vite's legacy default.
    target: "es2022",
    sourcemap: true,
  },
});
