import { readZip } from './save-archive.js';
const TOTAL = 512 * 1024 * 1024;
const LIMITS = {archive: TOTAL, file: 128 * 1024 * 1024, total: TOTAL, entries: 20000};

// Feed ZIP entries to the existing folder importer without flattening resources or merging packages.
export async function expandGameFiles(files, signal) {
  const output = [];
  let total = 0;
  for (let index = 0; index < files.length; ++index) {
    if (signal?.aborted) throw new DOMException('Import cancelled', 'AbortError');
    const file = files[index];
    const topLevel = !file.webkitRelativePath || file.webkitRelativePath === file.name;
    if (!topLevel || !/\.zip$/i.test(file.name)) { total += file.size || 0; output.push(file); }
    else {
      if (file.size > LIMITS.archive) throw new Error('tooBig');
      const entries = await readZip(new Uint8Array(await file.arrayBuffer()), LIMITS);
      for (const [path, bytes] of entries) {
        if (signal?.aborted) throw new DOMException('Import cancelled', 'AbortError');
        total += bytes.byteLength;
        if (total > TOTAL || output.length >= LIMITS.entries) throw new Error('tooBig');
        const entry = new File([bytes], path.split('/').at(-1));
        Object.defineProperty(entry, 'webkitRelativePath', {value: `zip-${index}/${path}`});
        output.push(entry);
      }
    }
    if (total > TOTAL || output.length > LIMITS.entries) throw new Error('tooBig');
  }
  return output;
}
