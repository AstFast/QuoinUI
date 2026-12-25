// The sound card's side of the browser host.
//
// Preferred path: a SharedArrayBuffer ring written by the worker and read here, on the audio
// thread. Nothing about the audio path touches the page thread, so a janky canvas or a slow turn
// cannot delay it; the ring's depth is the only jitter buffer.
//
// Fallback path (no cross-origin isolation): stereo chunks posted by the worker and queued here.
// That path needs the worker to keep the queue ahead; the page forwards the chunks.
class QuoinAudio extends AudioWorkletProcessor {
  constructor(options) {
    super();
    this.active = false;
    this.primed = false;
    this.port.onmessage = (event) => {
      const message = event.data;
      if (message.type === "playback") {
        this.active = message.active;
        this.primed = false;
        if (message.reset && !this.ring) {
          this.left = []; this.right = []; this.frames = 0; this.consumed = 0;
        }
        return;
      }
      if (this.ring || !message.left || !message.right) return;
      this.left.push(new Float32Array(message.left));
      this.right.push(new Float32Array(message.right));
      this.frames += this.left[this.left.length - 1].length;
      while (this.frames > this.cap && this.left.length > 1) {
        const dropped = this.left.shift().length;
        this.frames -= dropped;
        this.consumed += dropped;
        this.right.shift();
      }
    };
    const ring = options && options.processorOptions && options.processorOptions.ring;
    if (ring) {
      const header = new Int32Array(ring, 0, 16);
      const cap = Atomics.load(header, 3) || 16384;
      this.ring = {
        header,
        cap,
        left: new Float32Array(ring, 64, cap),
        right: new Float32Array(ring, 64 + cap * 4, cap),
      };
      return;
    }
    this.ring = null;
    this.left = [];
    this.right = [];
    this.frames = 0;
    this.consumed = 0;
    // Two seconds of slack bounds memory if the tab throttles the worker for a while.
    this.cap = sampleRate * 2;
    this.report = 0;
  }

  process(_inputs, outputs) {
    const out = outputs[0];
    if (!out || out.length === 0) return true;
    // Slot 5 is the host's playback gate. Idle/paused silence is not an underrun.
    const active = this.ring ? Atomics.load(this.ring.header, 5) === 1 : this.active;
    if (!active) {
      this.primed = false;
      for (const channel of out) channel.fill(0);
      return true;
    }
    if (this.ring) {
      this.pullRing(out);
    } else {
      this.playQueued(out);
    }
    return true;
  }

  // Reads the shared ring. The write index is published with an atomic store after the samples, so
  // a load here only ever sees whole frames; the read index is published after they are consumed.
  // The producer keeps the depth at its target, so this side never has to drop anything: a skip
  // here would look like consumption to the producer and start a refill/trim loop.
  pullRing(out) {
    const { header, cap, left, right } = this.ring;
    const outLeft = out[0];
    const outRight = out.length > 1 ? out[1] : out[0];
    const write = Atomics.load(header, 1);
    const read = Atomics.load(header, 0);
    const available = (write - read + cap) % cap;
    if (!this.primed && available < outLeft.length) {
      for (const channel of out) channel.fill(0);
      return;
    }
    this.primed = true;
    const take = Math.min(available, outLeft.length);
    let copied = 0;
    while (copied < take) {
      const from = (read + copied) % cap;
      const run = Math.min(take - copied, cap - from);
      outLeft.set(left.subarray(from, from + run), copied);
      outRight.set(right.subarray(from, from + run), copied);
      copied += run;
    }
    if (take < outLeft.length) {
      outLeft.fill(0, take);
      if (outRight !== outLeft) outRight.fill(0, take);
      Atomics.add(header, 2, outLeft.length - take);
    }
    if (take > 0) Atomics.store(header, 0, (read + take) % cap);
  }

  // Legacy postMessage queue.
  playQueued(out) {
    const left = out[0];
    const right = out.length > 1 ? out[1] : out[0];
    let at = 0;
    while (at < left.length) {
      if (this.left.length === 0) {
        left.fill(0, at);
        if (right !== left) right.fill(0, at);
        break;
      }
      const chunkLeft = this.left[0];
      const chunkRight = this.right[0];
      const take = Math.min(left.length - at, chunkLeft.length);
      left.set(chunkLeft.subarray(0, take), at);
      right.set(chunkRight.subarray(0, take), at);
      this.frames -= take;
      this.consumed += take;
      at += take;
      if (take === chunkLeft.length) {
        this.left.shift();
        this.right.shift();
      } else {
        this.left[0] = chunkLeft.subarray(take);
        this.right[0] = chunkRight.subarray(take);
      }
    }
    // Eight render quanta (about 23 ms at 44.1 kHz). A monotonic consumption counter lets the
    // worker include chunks still in transit instead of refilling the same stale deficit twice.
    if (++this.report >= 8) {
      this.report = 0;
      this.port.postMessage({ buffered: this.frames, consumed: this.consumed });
    }
  }
}

registerProcessor('quoin-audio', QuoinAudio);
