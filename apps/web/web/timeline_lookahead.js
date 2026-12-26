// Opt-in bounded scheduler for a previously validated MSE timeline.
// This does not infer codec compatibility or compress wall-clock gaps.
class AegivueTimelineLookahead {
  constructor(coordinator, { aheadSeconds = 30, behindSeconds = 20,
      onError = () => {}, now = () => Date.now() } = {}) {
    if (!coordinator || typeof coordinator.enqueue !== 'function')
      throw new TypeError('Coordinator required');
    if (!(aheadSeconds > 0 && behindSeconds >= 0))
      throw new RangeError('Invalid buffer limits');
    this.coordinator = coordinator;
    this.aheadSeconds = aheadSeconds;
    this.behindSeconds = behindSeconds;
    this.onError = onError;
    this.now = now;
    this.items = [];
    this.nextIndex = 0;
    this.inFlight = false;
    this.generation = 0;
    this.disposed = false;
    this.retryAfterMs = 0;
    this.consecutiveFailures = 0;
  }

  setPlaylist(items) {
    if (this.disposed) throw new Error('Lookahead disposed');
    if (!Array.isArray(items)) throw new TypeError('Playlist must be an array');
    let end = -Infinity;
    for (const item of items) {
      if (!Number.isFinite(item.start) || !Number.isFinite(item.end) ||
          item.end <= item.start || item.start < end || !item.recording)
        throw new RangeError('Playlist must contain ordered, non-overlapping windows');
      end = item.end;
    }
    this.generation++;
    this.items = items.slice();
    this.nextIndex = 0;
    this.retryAfterMs = 0;
    this.consecutiveFailures = 0;
  }

  _isPermanentError(error) {
    const status = error?.status;
    if (typeof status === 'number' && status >= 400 && status < 500) return true;
    const message = error instanceof Error ? error.message : String(error ?? '');
    return /already covered|outside timeline/i.test(message);
  }

  _handleFetchFailure(error) {
    if (this._isPermanentError(error)) {
      this.nextIndex++;
      this.consecutiveFailures = 0;
      this.retryAfterMs = 0;
    } else {
      this.consecutiveFailures++;
      if (this.consecutiveFailures >= 3) {
        this.nextIndex++;
        this.consecutiveFailures = 0;
        this.retryAfterMs = 0;
      } else {
        const delayMs = Math.min(8000, 1000 * (2 ** (this.consecutiveFailures - 1)));
        this.retryAfterMs = this.now() + delayMs;
      }
    }
    this.onError(error);
  }

  tick(playhead) {
    if (this.disposed || !Number.isFinite(playhead) || playhead < 0) return;
    this.coordinator.stream?.trim(playhead);
    if (this.inFlight || this.now() < this.retryAfterMs) return;
    // Skip windows entirely behind the current playhead, without collapsing
    // genuine gaps in the recording timeline.
    while (this.nextIndex < this.items.length &&
           this.items[this.nextIndex].end <= playhead) this.nextIndex++;
    const item = this.items[this.nextIndex];
    if (!item || item.start > playhead + this.aheadSeconds) return;
    this.inFlight = true;
    const version = this.generation;
    Promise.resolve().then(() => this.coordinator.enqueue(item.recording))
      .then(() => {
        if (!this.disposed && this.generation === version) {
          this.nextIndex++;
          this.consecutiveFailures = 0;
          this.retryAfterMs = 0;
        }
      })
      .catch((error) => {
        if (!this.disposed && this.generation === version) {
          this._handleFetchFailure(error);
        }
      })
      .finally(() => {
        if (this.generation === version) this.inFlight = false;
      });
  }

  async seek(targetSeconds) {
    if (this.disposed || !Number.isFinite(targetSeconds) || targetSeconds < 0) return;
    this.generation++;
    this.nextIndex = 0;
    this.inFlight = false;
    this.retryAfterMs = 0;
    this.consecutiveFailures = 0;
    await this.coordinator.reset?.();
    this.coordinator.seekTo?.(targetSeconds);
  }

  resolvePlaybackPosition(playhead) {
    if (!Number.isFinite(playhead) || playhead < 0) {
      return { inGap: false, ended: true };
    }
    let previousEnd = 0;
    for (const item of this.items) {
      if (playhead >= item.start && playhead < item.end) {
        return { inGap: false, ended: false, item };
      }
      if (playhead < item.start) {
        return {
          inGap: true,
          ended: false,
          gapStart: previousEnd,
          gapEnd: item.start,
          nextPlayhead: item.start,
          nextItem: item,
        };
      }
      previousEnd = item.end;
    }
    return { inGap: false, ended: true };
  }

  dispose() {
    this.disposed = true;
    this.generation++;
    this.items = [];
  }
}
window.AegivueTimelineLookahead = AegivueTimelineLookahead;
