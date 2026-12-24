// Dedicated recorded-timeline media buffer. This module intentionally does not
// handle standalone faststart MP4 files: append() accepts codec-compatible
// fragmented MP4 initialization/media fragments from the streaming API.
class AegivueTimelineStream {
  constructor(video, { mimeType, behindSeconds = 30, aheadSeconds = 90 } = {}) {
    if (!video || !mimeType) throw new TypeError('video and mimeType required');
    if (!window.MediaSource || !MediaSource.isTypeSupported(mimeType)) {
      throw new Error('Timeline streaming codec is not supported by this browser');
    }
    this.video = video;
    this.mimeType = mimeType;
    this.behindSeconds = behindSeconds;
    this.aheadSeconds = aheadSeconds;
    this.mediaSource = new MediaSource();
    this.sourceBuffer = null;
    this.queue = [];
    this.closed = false;
    this.activeAppend = null;
    this.objectUrl = URL.createObjectURL(this.mediaSource);
    this.video.src = this.objectUrl;
    this.onUpdateEnd = () => {
      this.activeAppend?.resolve();
      this.activeAppend = null;
      this.flush();
    };
    this.onUpdateError = () => {
      this.activeAppend?.reject(new Error('SourceBuffer append failed'));
      this.activeAppend = null;
      // Drop the pending continuation: decoding is not reliable after failure.
      for (const item of this.queue.splice(0)) item.reject?.(new Error('SourceBuffer failed'));
    };
    this.onSourceOpen = () => {
      if (this.closed) return;
      this.sourceBuffer = this.mediaSource.addSourceBuffer(this.mimeType);
      this.sourceBuffer.mode = 'segments';
      this.sourceBuffer.addEventListener('updateend', this.onUpdateEnd);
      this.sourceBuffer.addEventListener('error', this.onUpdateError);
      this.flush();
    };
    this.mediaSource.addEventListener('sourceopen', this.onSourceOpen, { once: true });
  }

  // appendFragment is serialized; callers must supply a valid fMP4 init
  // segment before any media fragments and ensure monotonically increasing
  // decode timestamps within a continuity period.
  appendFragment(data, { timestampOffset, appendWindowStart, appendWindowEnd } = {}) {
    if (this.closed) return Promise.reject(new Error('Timeline stream closed'));
    if (!(data instanceof ArrayBuffer)) {
      return Promise.reject(new TypeError('Expected an ArrayBuffer'));
    }
    return new Promise((resolve, reject) => {
      this.queue.push({ type: 'append', data, timestampOffset, appendWindowStart, appendWindowEnd, resolve, reject });
      this.flush();
    });
  }

  seekTo(seconds) {
    if (!Number.isFinite(seconds) || seconds < 0) return;
    this.video.currentTime = seconds;
  }

  bufferedRanges() {
    const ranges = this.sourceBuffer?.buffered;
    if (!ranges) return [];
    const result = [];
    for (let i = 0; i < ranges.length; i++) {
      result.push({ start: ranges.start(i), end: ranges.end(i) });
    }
    return result;
  }

  clearBuffer() {
    if (this.closed) return Promise.resolve();
    const resetError = new Error('Timeline buffer reset');
    if (this.activeAppend) {
      const active = this.activeAppend;
      this.activeAppend = null;
      try {
        if (this.sourceBuffer?.updating) this.sourceBuffer.abort();
      } catch (_) {}
      active.reject?.(resetError);
    }
    for (const item of this.queue.splice(0)) {
      item.reject?.(resetError);
    }
    return new Promise((resolve, reject) => {
      this.queue.push({ type: 'clear', resolve, reject });
      this.flush();
    });
  }

  trim(currentTime = this.video.currentTime) {
    if (this.closed || !Number.isFinite(currentTime)) return;
    const behindCutoff = Math.max(0, currentTime - this.behindSeconds);
    const aheadCutoff = currentTime + this.aheadSeconds;
    this.queue.push({ type: 'trim-behind', cutoff: behindCutoff });
    this.queue.push({ type: 'trim-ahead', cutoff: aheadCutoff });
    this.flush();
  }

  _evictForQuota() {
    const ranges = this.sourceBuffer?.buffered;
    if (!ranges || ranges.length === 0) return false;
    const now = Number.isFinite(this.video.currentTime) ? this.video.currentTime : 0;
    const behindCutoff = Math.max(0, now - Math.min(this.behindSeconds, 5));
    if (ranges.start(0) < behindCutoff) {
      const end = Math.min(ranges.end(0), behindCutoff);
      if (end > ranges.start(0)) {
        this.sourceBuffer.remove(ranges.start(0), end);
        return true;
      }
    }
    const last = ranges.length - 1;
    const aheadCutoff = now + Math.max(5, Math.min(this.aheadSeconds / 2, 15));
    if (ranges.end(last) > aheadCutoff) {
      const start = Math.max(ranges.start(last), aheadCutoff);
      if (ranges.end(last) > start) {
        this.sourceBuffer.remove(start, ranges.end(last));
        return true;
      }
    }
    return false;
  }

  _applyAppendWindow(item) {
    if (item.appendWindowStart === undefined && item.appendWindowEnd === undefined) return;
    this.sourceBuffer.appendWindowStart = 0;
    this.sourceBuffer.appendWindowEnd = Infinity;
    if (item.appendWindowEnd !== undefined) {
      this.sourceBuffer.appendWindowEnd = item.appendWindowEnd;
    }
    if (item.appendWindowStart !== undefined) {
      this.sourceBuffer.appendWindowStart = item.appendWindowStart;
    }
  }

  _applyAppend(item) {
    if (item.timestampOffset !== undefined) {
      this.sourceBuffer.timestampOffset = item.timestampOffset;
    }
    this._applyAppendWindow(item);
    this.activeAppend = item;
    this.sourceBuffer.appendBuffer(item.data);
  }

  _applyClear(item) {
    const ranges = this.sourceBuffer.buffered;
    if (!ranges.length) {
      item.resolve?.();
      this.flush();
      return;
    }
    this.activeAppend = item;
    this.sourceBuffer.remove(ranges.start(0), ranges.end(ranges.length - 1));
  }

  _applyTrimBehind(cutoff) {
    const ranges = this.sourceBuffer.buffered;
    if (!ranges.length || ranges.start(0) >= cutoff) {
      this.flush();
      return;
    }
    this.sourceBuffer.remove(ranges.start(0), Math.min(ranges.end(0), cutoff));
  }

  _applyTrimAhead(cutoff) {
    const ranges = this.sourceBuffer.buffered;
    if (!ranges.length) {
      this.flush();
      return;
    }
    const last = ranges.length - 1;
    if (ranges.end(last) <= cutoff) {
      this.flush();
      return;
    }
    this.sourceBuffer.remove(Math.max(ranges.start(last), cutoff), ranges.end(last));
  }

  _retryAfterQuota(item, error) {
    if (item.type !== 'append' || error?.name !== 'QuotaExceededError' || item.retried) {
      return false;
    }
    item.retried = true;
    try {
      if (!this._evictForQuota()) return false;
      this.queue.unshift(item);
      return true;
    } catch (_) {
      return false;
    }
  }

  _runQueueItem(item) {
    switch (item.type) {
      case 'append':
        this._applyAppend(item);
        return;
      case 'clear':
        this._applyClear(item);
        return;
      case 'trim-behind':
        this._applyTrimBehind(item.cutoff);
        return;
      case 'trim-ahead':
        this._applyTrimAhead(item.cutoff);
        return;
    }
  }

  _handleFlushError(item, error) {
    if (item === this.activeAppend) this.activeAppend = null;
    if (this._retryAfterQuota(item, error)) return;
    item.reject?.(error);
    this.flush();
  }

  flush() {
    if (this.closed || !this.sourceBuffer || this.sourceBuffer.updating) return;
    const item = this.queue.shift();
    if (!item) return;
    try {
      this._runQueueItem(item);
    } catch (error) {
      this._handleFlushError(item, error);
    }
  }

  dispose() {
    if (this.closed) return;
    this.closed = true;
    this.activeAppend?.reject(new Error('Timeline stream closed'));
    this.activeAppend = null;
    for (const item of this.queue.splice(0)) {
      item.reject?.(new Error('Timeline stream closed'));
    }
    if (this.sourceBuffer) {
      this.sourceBuffer.removeEventListener('updateend', this.onUpdateEnd);
      this.sourceBuffer.removeEventListener('error', this.onUpdateError);
      try { if (this.sourceBuffer.updating) this.sourceBuffer.abort(); } catch (_) {}
    }
    if (this.mediaSource.readyState === 'open') {
      try { this.mediaSource.endOfStream(); } catch (_) {}
    }
    this.video.pause();
    this.video.removeAttribute('src');
    this.video.load();
    URL.revokeObjectURL(this.objectUrl);
  }
}

window.AegivueTimelineStream = AegivueTimelineStream;
