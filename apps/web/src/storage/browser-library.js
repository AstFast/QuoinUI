import { cacheDirName, pathParts } from "./paths.js";
import { mergeInitialSaves, isInitialSave } from "./save-baseline.js";

// Each host owns its connection and channel; importing this module never opens browser storage.
export function createLibrary(platform = globalThis) {
  const { indexedDB, navigator, BroadcastChannel, crypto } = platform;
  const DB_NAME = "quoin";
  let database = null;
  let opening = null;
  let disposed = false;
  const syncChannel =
    typeof BroadcastChannel === "function" ? new BroadcastChannel("quoin-sync") : null;

  function announceChange() {
    try {
      if (syncChannel) syncChannel.postMessage("changed");
    } catch {}
  }

  function openDb() {
    if (disposed) return Promise.reject(new Error("libraryDisposed"));
    if (database) return Promise.resolve(database);
    if (opening) return opening;
    opening = new Promise((resolve, reject) => {
      let abandoned = false;
      const request = indexedDB.open(DB_NAME, 2);
      request.onupgradeneeded = () => {
        if (disposed || abandoned) { request.transaction?.abort(); return; }
        const db = request.result;
        if (!db.objectStoreNames.contains("packs")) {
          db.createObjectStore("packs", { keyPath: "key" });
        }
        if (!db.objectStoreNames.contains("saves")) {
          db.createObjectStore("saves", { keyPath: "key" });
        }
        if (!db.objectStoreNames.contains("fonts")) {
          db.createObjectStore("fonts", { keyPath: "slot" });
        }
      };
      request.onsuccess = () => {
        const connected = request.result;
        if (disposed || abandoned) { connected.close(); reject(new Error("libraryDisposed")); return; }
        database = connected;
        connected.onversionchange = () => {
          connected.close();
          if (database === connected) database = null;
        };
        resolve(connected);
      };
      request.onerror = () => { abandoned = true; reject(request.error); };
      request.onblocked = () => {
        abandoned = true;
        reject(new Error("database upgrade blocked; close other Quoin tabs and retry"));
      };
    }).finally(() => { opening = null; });
    return opening;
  }

  async function store(name, mode, run) {
    const db = await openDb();
    if (disposed) throw new Error("libraryDisposed");
    return new Promise((resolve, reject) => {
      const tx = db.transaction(name, mode);
      const request = run(tx.objectStore(name));
      tx.oncomplete = () => resolve(request.result);
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error || new Error("storage transaction aborted"));
    });
  }

  async function opfs() {
    if (disposed) throw new Error("libraryDisposed");
    if (!navigator.storage || !navigator.storage.getDirectory) {
      throw new Error("noOpfs");
    }
    const root = await navigator.storage.getDirectory();
    if (disposed) throw new Error("libraryDisposed");
    return root.getDirectoryHandle("packs", { create: true });
  }

  async function cachePack(key, entries) {
    const packs = await opfs();
    const dirName = `${cacheDirName(key)}-${crypto.randomUUID()}`;
    // A re-import must not inherit files from the previous contents: a pack that dropped a
    // resource would otherwise keep loading the stale copy from its own cache.
    try {
      await packs.removeEntry(dirName, { recursive: true });
    } catch {}
    const dir = await packs.getDirectoryHandle(dirName, { create: true });
    for (const [path, bytes] of entries) {
      const parts = pathParts(path);
      if (parts.length === 0) throw new Error("empty pack file path");
      let at = dir;
      for (const part of parts.slice(0, -1)) {
        at = await at.getDirectoryHandle(part, { create: true });
      }
      const file = await at.getFileHandle(parts[parts.length - 1], { create: true });
      const writable = await file.createWritable();
      await writable.write(bytes);
      await writable.close();
    }
    return dirName;
  }

  async function readPackCache(dirName, onProgress) {
    const packs = await opfs();
    const dir = await packs.getDirectoryHandle(dirName);
    const entries = [];
    let done = 0;
    const walk = async (handle, prefix) => {
      for await (const [name, child] of handle.entries()) {
        const path = prefix ? `${prefix}/${name}` : name;
        if (child.kind === "directory") {
          await walk(child, path);
        } else {
          const file = await child.getFile();
          entries.push([path, new Uint8Array(await file.arrayBuffer())]);
          done += 1;
          if (onProgress && (done < 4 || done % 8 === 0)) onProgress(done);
        }
      }
    };
    await walk(dir, "");
    return entries;
  }

  async function forgetPack(meta) {
    const db = await openDb();
    if (disposed) throw new Error("libraryDisposed");
    await new Promise((resolve, reject) => {
      const tx = db.transaction(["packs", "saves"], "readwrite");
      tx.objectStore("packs").delete(meta.key);
      tx.objectStore("saves").delete(meta.key);
      tx.oncomplete = resolve;
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error || new Error("delete transaction aborted"));
    });
    try {
      const packs = await opfs();
      await packs.removeEntry(meta.dirName, { recursive: true });
    } catch {}
    announceChange();
  }

  async function loadSaved(key) {
    const entry = await store("saves", "readonly", (s) => s.get(key));
    return entry && entry.files ? entry.files : [];
  }

  async function persistSaves(key, files) {
    if (!key) return;
    await store("saves", "readwrite", (s) => s.put({ key, files, updated: Date.now() }));
    announceChange();
  }

  // Commit the installation and its initial progress in the same transaction. Migration reads
  // the latest overlay inside that transaction so another tab's newer save always wins.
  async function commitSaveLayout(meta, initialFiles, create = false) {
    const db = await openDb();
    if (disposed) throw new Error("libraryDisposed");
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["packs", "saves"], "readwrite");
      const packs = tx.objectStore("packs");
      const saves = tx.objectStore("saves");
      const packRequest = packs.get(meta.key);
      const saveRequest = saves.get(meta.key);
      let result;
      let completed = 0;
      const ready = () => {
        if (++completed !== 2) return;
        const existing = packRequest.result;
        if (!create && !existing) { tx.abort(); return; }
        if (!create && existing.saveLayout === 1) { result = existing; return; }
        const previous = saveRequest.result;
        const files = mergeInitialSaves(initialFiles, previous?.files || []);
        result = { ...(create ? meta : existing), saveLayout: 1, savePaths: initialFiles.filter(([name]) => isInitialSave(name)).map(([name]) => name) };
        if (create) packs.add(result); else packs.put(result);
        if (files.length || previous) saves.put({ key: meta.key, files, updated: previous?.updated || Date.now() });
      };
      packRequest.onsuccess = ready;
      saveRequest.onsuccess = ready;
      tx.oncomplete = () => { announceChange(); resolve(result); };
      tx.onerror = () => reject(tx.error);
      tx.onabort = () => reject(tx.error || new Error("installation transaction aborted"));
    });
  }

  async function allPacks() {
    return (await store("packs", "readonly", (s) => s.getAll())) || [];
  }

  async function allSaves() {
    return (await store("saves", "readonly", (s) => s.getAll())) || [];
  }

  // Imported BBF faces, keyed by AEEFont designator: what a load hands the wasm session.
  async function allFonts() {
    try {
      return (await store("fonts", "readonly", (s) => s.getAll())) || [];
    } catch {
      return [];
    }
  }

  async function putFont(entry) {
    await store("fonts", "readwrite", (s) => s.put(entry));
    announceChange();
  }

  async function deleteFont(slot) {
    await store("fonts", "readwrite", (s) => s.delete(slot));
    announceChange();
  }

  async function deleteSaves(key) {
    await store("saves", "readwrite", (s) => s.delete(key));
    announceChange();
  }


  function subscribe(listener) {
    syncChannel?.addEventListener("message", listener);
    return () => syncChannel?.removeEventListener("message", listener);
  }
  function dispose() {
    if (disposed) return;
    disposed = true;
    syncChannel?.close();
    database?.close();
    database = null;
  }
  return { store, opfs, cachePack, readPackCache, forgetPack, loadSaved, persistSaves, commitSaveLayout,
    allPacks, allSaves, allFonts, putFont, deleteFont, deleteSaves, announceChange, subscribe, dispose };
}
