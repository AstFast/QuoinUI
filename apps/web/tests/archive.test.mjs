import assert from "node:assert/strict";
import test from "node:test";
import { makeZip, readZip, readLimited } from "../src/storage/save-archive.js";

const zip = async (entries) => new Uint8Array(await makeZip(entries).arrayBuffer());
const save = ["folder/save.dat", new Uint8Array([1, 2, 3])];
test("save archive round trips names and bytes", async () => {
  assert.deepEqual(await readZip(await zip([save])), [save]);
});
test("damaged stored bytes fail the CRC check", async () => {
  const bytes = await zip([save]);
  bytes[30 + new TextEncoder().encode(save[0]).length] ^= 1;
  await assert.rejects(readZip(bytes), /badZip/);
});
test("parent paths and duplicate normalised names are refused", async () => {
  await assert.rejects(readZip(await zip([["../save", save[1]]])), /badZip/);
  await assert.rejects(readZip(await zip([["save", save[1]], ["./save", save[1]]])), /badZip/);
});
test("truncated records produce a format error", async () => {
  const bytes = await zip([save]);
  await assert.rejects(readZip(bytes.slice(0, -2)), /badZip/);
});
test("stream limit cancels before collecting the complete output", async () => {
  let cancelled = false;
  const stream = new ReadableStream({
    start(controller) { controller.enqueue(new Uint8Array(6)); controller.enqueue(new Uint8Array(6)); },
    cancel() { cancelled = true; },
  });
  await assert.rejects(readLimited(stream, 8), /tooBig/);
  assert(cancelled);
});
