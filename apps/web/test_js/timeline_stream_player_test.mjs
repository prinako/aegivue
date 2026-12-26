import assert from 'node:assert/strict';
import test from 'node:test';

class FakeTimeRanges {
  constructor(ranges) {
    this._ranges = ranges;
  }
  get length() {
    return this._ranges.length;
  }
  start(index) {
    return this._ranges[index][0];
  }
  end(index) {
    return this._ranges[index][1];
  }
}

class FakeSourceBuffer extends EventTarget {
  constructor({ ranges = [], quotaFailures = 0 } = {}) {
    super();
    this.mode = 'segments';
    this.updating = false;
    this.timestampOffset = 0;
    this.appendWindowStart = 0;
    this.appendWindowEnd = Infinity;
    this._ranges = ranges.map((r) => [...r]);
    this.quotaFailures = quotaFailures;
    this.appends = [];
    this.removes = [];
  }

  get buffered() {
    return new FakeTimeRanges(this._ranges);
  }

  appendBuffer(data) {
    if (this.quotaFailures > 0) {
      this.quotaFailures--;
      const error = new Error('Buffer full');
      error.name = 'QuotaExceededError';
      throw error;
    }
    this.updating = true;
    this.appends.push({
      size: data.byteLength,
      timestampOffset: this.timestampOffset,
      appendWindowStart: this.appendWindowStart,
      appendWindowEnd: this.appendWindowEnd,
    });
    queueMicrotask(() => {
      this.updating = false;
      this.dispatchEvent(new Event('updateend'));
    });
  }

  remove(start, end) {
    this.updating = true;
    this.removes.push([start, end]);
    this._ranges = this._ranges
      .flatMap(([s, e]) => {
        if (end <= s || start >= e) return [[s, e]];
        const out = [];
        if (start > s) out.push([s, start]);
        if (end < e) out.push([end, e]);
        return out;
      });
    queueMicrotask(() => {
      this.updating = false;
      this.dispatchEvent(new Event('updateend'));
    });
  }

  abort() {
    this.updating = false;
  }
}

function setupMseEnv(sourceBufferFactory) {
  let latestSourceBuffer = null;
  class FakeMediaSource extends EventTarget {
    constructor() {
      super();
      this.readyState = 'open';
      queueMicrotask(() => this.dispatchEvent(new Event('sourceopen')));
    }
    static isTypeSupported() {
      return true;
    }
    addSourceBuffer() {
      latestSourceBuffer = sourceBufferFactory();
      return latestSourceBuffer;
    }
    endOfStream() {
      this.readyState = 'ended';
    }
  }
  globalThis.MediaSource = FakeMediaSource;
  globalThis.window = { MediaSource: FakeMediaSource };
  globalThis.URL.createObjectURL = () => 'blob:fake-timeline';
  globalThis.URL.revokeObjectURL = () => {};
  return () => latestSourceBuffer;
}

const makeVideo = (currentTime = 0) => ({
  currentTime,
  src: '',
  pause() {},
  removeAttribute() {},
  load() {},
});

const settle = async () => {
  for (let i = 0; i < 10; i++) await Promise.resolve();
};

setupMseEnv(() => new FakeSourceBuffer());
await import('../web/timeline_stream_player.js');
const TimelineStream = window.AegivueTimelineStream;

test('recovers from QuotaExceededError by evicting old buffered footage and retrying once', async () => {
  const getBuffer = setupMseEnv(
    () => new FakeSourceBuffer({ ranges: [[0, 60]], quotaFailures: 1 }),
  );
  const video = makeVideo(50);
  const stream = new TimelineStream(video, {
    mimeType: 'video/mp4; codecs="avc1.640028"',
    behindSeconds: 30,
    aheadSeconds: 60,
  });

  await stream.appendFragment(new ArrayBuffer(16), { timestampOffset: 60 });

  const buffer = getBuffer();
  assert.equal(buffer.removes.length, 1);
  assert.equal(buffer.removes[0][0], 0);
  assert(buffer.removes[0][1] > 0 && buffer.removes[0][1] <= 45);
  assert.equal(buffer.appends.length, 1);
  assert.equal(buffer.appends[0].size, 16);
  stream.dispose();
});

test('evicts far-ahead buffer on QuotaExceededError when nothing behind playhead can be removed', async () => {
  const getBuffer = setupMseEnv(
    () => new FakeSourceBuffer({ ranges: [[10, 120]], quotaFailures: 1 }),
  );
  const video = makeVideo(12);
  const stream = new TimelineStream(video, {
    mimeType: 'video/mp4; codecs="avc1.640028"',
    behindSeconds: 30,
    aheadSeconds: 60,
  });

  await stream.appendFragment(new ArrayBuffer(16), { timestampOffset: 120 });

  const buffer = getBuffer();
  assert.equal(buffer.removes.length, 1);
  assert(buffer.removes[0][0] >= 20);
  assert.equal(buffer.removes[0][1], 120);
  assert.equal(buffer.appends.length, 1);
  stream.dispose();
});

test('fails cleanly when QuotaExceededError persists after eviction retry', async () => {
  const getBuffer = setupMseEnv(
    () => new FakeSourceBuffer({ ranges: [[0, 60]], quotaFailures: 3 }),
  );
  const stream = new TimelineStream(makeVideo(50), {
    mimeType: 'video/mp4; codecs="avc1.640028"',
  });

  await assert.rejects(
    stream.appendFragment(new ArrayBuffer(16)),
    (error) => error.name === 'QuotaExceededError',
  );
  assert.equal(getBuffer().removes.length, 1);
  stream.dispose();
});

test('trim enforces both behindSeconds and aheadSeconds bounds', async () => {
  const getBuffer = setupMseEnv(
    () => new FakeSourceBuffer({ ranges: [[0, 200]] }),
  );
  const stream = new TimelineStream(makeVideo(100), {
    mimeType: 'video/mp4; codecs="avc1.640028"',
    behindSeconds: 20,
    aheadSeconds: 40,
  });

  await settle();
  stream.trim(100);
  await settle();

  const buffer = getBuffer();
  assert.deepEqual(buffer.removes, [
    [0, 80],
    [140, 200],
  ]);
  stream.dispose();
});

test('clearBuffer removes all buffered ranges and rejects queued appends', async () => {
  const getBuffer = setupMseEnv(
    () => new FakeSourceBuffer({ ranges: [[0, 30], [40, 80]] }),
  );
  const stream = new TimelineStream(makeVideo(50), {
    mimeType: 'video/mp4; codecs="avc1.640028"',
  });

  await settle();
  await stream.clearBuffer();

  const buffer = getBuffer();
  assert.deepEqual(buffer.removes, [[0, 80]]);
  assert.equal(buffer.buffered.length, 0);
  stream.dispose();
});
