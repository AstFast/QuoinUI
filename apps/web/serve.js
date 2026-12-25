// Static server for the built bundle, for runs that need the audio ring.
//
// The page uses SharedArrayBuffer when `crossOriginIsolated` is true, which requires the
// cross-origin isolation headers below on every response. `npm run dev` and `npm run preview`
// send them already; this is for a host that only serves files:
//
//     npm run build
//     node serve.js dist 8080
//
// Any static host in production must send the same two headers (and CORP is harmless).
// This file is an ES module because package.json says `"type": "module"` (Vite's entry points
// are); a CommonJS `require` here fails on the first line.
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

const root = path.resolve(process.argv[2] || "dist");
const port = Number(process.argv[3] || 8080);

const types = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".css": "text/css",
  ".json": "application/json",
  ".map": "application/json",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".ico": "image/x-icon",
  ".webmanifest": "application/manifest+json",
  ".woff2": "font/woff2",
};

const COMPRESSIBLE = new Set([".html", ".js", ".mjs", ".css", ".json", ".map", ".svg", ".wasm", ".webmanifest"]);

http
  .createServer((req, res) => {
    let pathname;
    try {
      pathname = decodeURIComponent(new URL(req.url, "http://x").pathname);
    } catch {
      res.writeHead(400).end("bad request");
      return;
    }
    if (pathname.endsWith("/")) pathname += "index.html";
    const file = path.join(root, pathname);
    if (!file.startsWith(root + path.sep)) {
      res.writeHead(403).end("forbidden");
      return;
    }
    const ext = path.extname(file).toLowerCase();
    fs.stat(file, (statError, stat) => {
      if (statError || !stat.isFile()) {
        res.writeHead(404).end("not found");
        return;
      }
      const etag = `W/"${stat.size.toString(16)}-${Math.trunc(stat.mtimeMs).toString(16)}"`;
      const baseHeaders = {
        "content-type": types[ext] || "application/octet-stream",
        // Hashed Vite assets are immutable; fixed-name files revalidate cheaply through the ETag.
        "cache-control": pathname.startsWith("/assets/")
          ? "public, max-age=31536000, immutable"
          : "no-cache",
        etag,
        // Cross-origin isolation: SharedArrayBuffer (the worker/worklet audio ring) needs it.
        "cross-origin-opener-policy": "same-origin",
        "cross-origin-embedder-policy": "require-corp",
        "cross-origin-resource-policy": "same-origin",
        "x-content-type-options": "nosniff",
      };
      if (req.headers["if-none-match"] === etag) {
        res.writeHead(304, baseHeaders).end();
        return;
      }
      fs.readFile(file, (error, bytes) => {
        if (error) {
          res.writeHead(404).end("not found");
          return;
        }
        const headers = { ...baseHeaders };
        let body = bytes;
        const accept = String(req.headers["accept-encoding"] || "");
        if (COMPRESSIBLE.has(ext) && bytes.length > 1024) {
          headers.vary = "accept-encoding";
          if (/\bbr\b/.test(accept)) {
            body = zlib.brotliCompressSync(bytes, {
              params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 5 },
            });
            headers["content-encoding"] = "br";
          } else if (/\bgzip\b/.test(accept)) {
            body = zlib.gzipSync(bytes, { level: 6 });
            headers["content-encoding"] = "gzip";
          }
        }
        res.writeHead(200, headers);
        res.end(req.method === "HEAD" ? undefined : body);
      });
    });
  })
  .listen(port, "127.0.0.1", () => console.log(`serving ${root} on ${port}`));
