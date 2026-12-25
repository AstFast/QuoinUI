// A bounded jitter budget, driven by observed scheduling gaps rather than guest virtual time.
export class AudioBufferBudget {
  constructor() { this.targetMs = 80; this.lastPressureAt = 0; this.lastDecayAt = 0; }
  observe(now, gapMs, missingFrames = 0) {
    const needed = Math.min(240, Math.max(80, Math.ceil(gapMs + 32), missingFrames > 0 ? this.targetMs + 20 : 0));
    if (needed > this.targetMs || missingFrames > 0) {
      this.targetMs = Math.max(this.targetMs, needed);
      this.lastPressureAt = now;
      this.lastDecayAt = now;
    } else if (now - this.lastPressureAt > 10000 && now - this.lastDecayAt >= 1000) {
      this.targetMs = Math.max(80, this.targetMs - 5);
      this.lastDecayAt = now;
    }
    return this.targetMs;
  }
}
