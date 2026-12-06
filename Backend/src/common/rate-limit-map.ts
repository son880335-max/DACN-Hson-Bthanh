export interface RateLimitEntry {
  count: number;
  resetAt: number;
}

/**
 * Bounded in-memory counter map that prunes expired entries and evicts the oldest key
 * when reaching maxEntries so long-running API processes cannot leak unbounded memory.
 */
export class BoundedRateMap {
  private readonly store = new Map<string, RateLimitEntry>();

  constructor(private readonly maxEntries = 10_000) {}

  prune(now = Date.now()) {
    for (const [k, v] of this.store) {
      if (v.resetAt <= now) {
        this.store.delete(k);
      }
    }
  }

  get(key: string): RateLimitEntry | undefined {
    return this.store.get(key);
  }

  has(key: string): boolean {
    return this.store.has(key);
  }

  set(key: string, entry: RateLimitEntry, now = Date.now()) {
    if (!this.store.has(key) && this.store.size >= this.maxEntries) {
      this.prune(now);
      if (this.store.size >= this.maxEntries) {
        const oldestKey = this.store.keys().next().value;
        if (oldestKey !== undefined) {
          this.store.delete(oldestKey);
        }
      }
    }
    this.store.set(key, entry);
  }

  delete(key: string) {
    this.store.delete(key);
  }

  clear() {
    this.store.clear();
  }

  get size() {
    return this.store.size;
  }

  [Symbol.iterator]() {
    return this.store[Symbol.iterator]();
  }
}
