import { pathParts, keyOf } from "./paths.js";
import { isInitialSave } from "./save-baseline.js";

export function moduleCandidates(files) {
  const nameOf = (file) => (file.webkitRelativePath || file.name).replaceAll("\\", "/");
  // Prefer .mod over .dll, and let the player choose when a folder holds several games.
  const directoryOf = (file) => nameOf(file).split("/").slice(0, -1).join("/");
  const modDirectories = new Set(files.filter((file) => /\.mod$/i.test(file.name)).map(directoryOf));
  const pool = files.filter((file) => /\.mod$/i.test(file.name) || (/\.dll$/i.test(file.name) && !modDirectories.has(directoryOf(file))));
  return pool.map((file) => {
    const modulePath = nameOf(file);
    const cut = modulePath.lastIndexOf("/");
    const dirPath = cut >= 0 ? modulePath.slice(0, cut) : "";
    const dir = dirPath ? dirPath.slice(dirPath.lastIndexOf("/") + 1) : "";
    const size = modulePath.split("/").slice(0, -1).reverse()
      .map((folder) => /[\[【](\d{2,4})[x×](\d{2,4})[\]】]/i.exec(folder)).find(Boolean);
    return {
      file,
      module: file.name,
      modulePath,
      dirPath,
      dir,
      width: size ? Number(size[1]) : 240,
      height: size ? Number(size[2]) : 320,
    };
  });
}

export function createImporter(library, platform = globalThis) {
  const { opfs } = library;
  const self = platform;
  const setTimeout = (...args) => platform.setTimeout(...args);
  let disposed = false;
  function cancelledImport() {
    const error = new Error("importCancelled");
    error.name = "AbortError";
    return error;
  }

  async function yieldToMain() {
    if (self.scheduler && typeof self.scheduler.yield === "function") {
      await self.scheduler.yield();
    } else {
      await new Promise((resolve) => setTimeout(resolve, 0));
    }
  }

  // Read one file at a time into the pack's OPFS cache instead of collecting every byte in page
  // memory. The draft then only holds metadata; launch reads the cache back in one pass for the
  // wasm module. This keeps a large folder from pinning the whole import in JS heap twice.
  async function buildDraft(files, candidate, onProgress, signal) {
    if (disposed || signal?.aborted) throw cancelledImport();
    const nameOf = (file) => (file.webkitRelativePath || file.name).replaceAll("\\", "/");
    const { dirPath, dir, module, width, height } = candidate;
    // Match the native loader: manifests may live beside the module's directory, or in
    // fs/mif beside fs/mod/<appid>. Never include a neighbouring application's manifest.
    const directoryParts = dirPath.split("/").filter(Boolean);
    const parent = directoryParts.slice(0, -1).join("/");
    const prefix = parent ? `${parent}/` : "";
    const companions = new Set(dir ? [`${prefix}${dir}.mif`, `${prefix}${dir}.bar`].map((path) => path.toLowerCase()) : []);
    if (directoryParts.at(-2)?.toLowerCase() === "mod") {
      const fs = directoryParts.slice(0, -2).join("/");
      companions.add(`${fs ? `${fs}/` : ""}mif/${dir}.mif`.toLowerCase());
    }
    const insideNames = new Set(files.map(nameOf).filter((path) => path.startsWith(`${dirPath}/`)).map((path) => path.slice(dirPath.length + 1).toLowerCase()));
    const packs = await opfs();
    const dirName = `stage-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
    try {
      await packs.removeEntry(dirName, { recursive: true });
    } catch {}
    const root = await packs.getDirectoryHandle(dirName, { create: true });
    let done = 0;
    let count = 0;
    let hasModule = false;
    const initialSaves = [];
    try {
      for (const file of files) {
        if (disposed || signal?.aborted) throw cancelledImport();
        done += 1;
        if (onProgress && (done === files.length || done % 8 === 0 || done < 4)) {
          onProgress(done, files.length);
        }
        let path = nameOf(file);
        if (dirPath.length > 0) {
          if (!path.startsWith(`${dirPath}/`)) {
            const leaf = path.slice(path.lastIndexOf("/") + 1);
            if (!companions.has(path.toLowerCase()) || insideNames.has(leaf.toLowerCase())) {
              if (done % 8 === 0) await yieldToMain();
              continue;
            }
            path = leaf;
          } else {
            path = path.slice(dirPath.length + 1);
          }
        }
        const parts = pathParts(path);
        if (parts.length === 0) continue;
        const buffer = await file.arrayBuffer();
        if (isInitialSave(parts.join("/"))) initialSaves.push([parts.join("/"), new Uint8Array(buffer)]);
        if (disposed || signal?.aborted) throw cancelledImport();
        let at = root;
        for (const part of parts.slice(0, -1)) {
          at = await at.getDirectoryHandle(part, { create: true });
        }
        const name = parts[parts.length - 1];
        const handle = await at.getFileHandle(name, { create: true });
        const writable = await handle.createWritable();
        await writable.write(new Uint8Array(buffer));
        await writable.close();
        count += 1;
        if (name.toLowerCase() === module.toLowerCase()) hasModule = true;
        if (done % 8 === 0) await yieldToMain();
      }
      if (disposed || signal?.aborted) throw cancelledImport();
    } catch (error) {
      try {
        await packs.removeEntry(dirName, { recursive: true });
      } catch {}
      throw error;
    }
    if (!hasModule) {
      try {
        await packs.removeEntry(dirName, { recursive: true });
      } catch {}
      throw new Error("noModule");
    }
    return {
      dir,
      module,
      width,
      height,
      stagedDirName: dirName,
      fileCount: count,
      initialSaves,
    };
  }

  async function discardDraft(draft) {
    if (!draft || !draft.stagedDirName) return;
    try {
      const packs = await opfs();
      await packs.removeEntry(draft.stagedDirName, { recursive: true });
    } catch {}
  }

  async function installBatch(files, candidates, onProgress, signal) {
    const results = [];
    for (const candidate of candidates) {
      if (disposed || signal?.aborted) break;
      let draft;
      try {
        const installId = globalThis.crypto.randomUUID();
        const key = `${keyOf(candidate)}@${installId}`;
        draft = await buildDraft(files, candidate, null, signal);
        if (disposed || signal?.aborted) throw cancelledImport();
        // Each import owns its metadata, cache, settings, locks and saves, including equal names.
        await library.commitSaveLayout({
          key, dir: draft.dir, module: draft.module, width: draft.width, height: draft.height,
          dirName: draft.stagedDirName, installId, sourcePath: candidate.dirPath || candidate.module, updated: Date.now(),
        }, draft.initialSaves, true);
        draft = null;
        library.announceChange();
        results.push({ module: candidate.modulePath, status: "imported" });
      } catch (error) {
        if (draft) await discardDraft(draft);
        if (error?.name === "AbortError") break;
        results.push({ module: candidate.modulePath, status: "failed", error: String(error?.message || error) });
      } finally {
        onProgress?.(results.length, candidates.length);
      }
    }
    return results;
  }

  // Walk the entries a drop hands us. A dropped folder is not expanded into File objects by the
  // browser (only picked folders get `webkitRelativePath`), so the directory reader is walked here
  // and each file is wrapped with the relative path the importer expects.
  async function walkDropEntry(entry, prefix, out) {
    const path = prefix ? `${prefix}/${entry.name}` : entry.name;
    if (entry.isFile) {
      const file = await new Promise((resolve, reject) => entry.file(resolve, reject));
      out.push({
        name: file.name,
        size: file.size,
        webkitRelativePath: path,
        arrayBuffer: () => file.arrayBuffer(),
      });
      return;
    }
    if (!entry.isDirectory) return;
    const reader = entry.createReader();
    for (;;) {
      const batch = await new Promise((resolve, reject) => reader.readEntries(resolve, reject));
      if (batch.length === 0) break;
      for (const child of batch) await walkDropEntry(child, path, out);
    }
  }

  async function filesFromDrop(dataTransfer) {
    const out = [];
    const items = dataTransfer.items ? Array.from(dataTransfer.items) : [];
    const entries = [];
    for (const item of items) {
      if (item.kind !== "file") continue;
      const entry = typeof item.webkitGetAsEntry === "function" ? item.webkitGetAsEntry() : null;
      if (entry) entries.push(entry);
      else if (typeof item.getAsFile === "function") {
        const file = item.getAsFile();
        if (file) out.push(file);
      }
    }
    for (const entry of entries) await walkDropEntry(entry, "", out);
    if (out.length === 0 && dataTransfer.files) {
      for (const file of Array.from(dataTransfer.files)) out.push(file);
    }
    return out;
  }

  return { buildDraft, discardDraft, installBatch, filesFromDrop, dispose() { disposed = true; } };
}
