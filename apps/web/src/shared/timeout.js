export function withTimeout(promise, ms, what, clock = globalThis) {
  let timer = 0;
  return Promise.race([
    promise.finally(() => clock.clearTimeout(timer)),
    new Promise((_, reject) => {
      timer = clock.setTimeout(() => reject(new Error(what)), ms);
    }),
  ]);
}

