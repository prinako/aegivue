import assert from 'node:assert/strict';
import test from 'node:test';

class FakeEventTarget {
  constructor() {
    this._listeners = new Map();
  }
  addEventListener(type, fn) {
    if (!this._listeners.has(type)) this._listeners.set(type, new Set());
    this._listeners.get(type).add(fn);
  }
  removeEventListener(type, fn) {
    this._listeners.get(type)?.delete(fn);
  }
  dispatchEvent(event) {
    for (const fn of [...(this._listeners.get(event.type) ?? [])]) {
      fn(event);
    }
    return true;
  }
}

class FakeVideo extends FakeEventTarget {
  constructor() {
    super();
    this.currentTime = 0;
    this.duration = 20;
    this.paused = true;
    this.ended = false;
    this.muted = false;
    this.src = '';
    this.playCalls = 0;
    this.pauseCalls = 0;
    this.fullscreenCalls = 0;
  }
  play() {
    this.playCalls++;
    this.paused = false;
    this.dispatchEvent({ type: 'play' });
    return Promise.resolve();
  }
  pause() {
    this.pauseCalls++;
    this.paused = true;
    this.dispatchEvent({ type: 'pause' });
  }
  removeAttribute() {
    this.src = '';
  }
  load() {}
  requestFullscreen() {
    this.fullscreenCalls++;
    return Promise.resolve();
  }
}

class FakeHTMLElement extends FakeEventTarget {
  constructor() {
    super();
    this._attrs = new Map();
    this.isConnected = false;
    this._video = new FakeVideo();
    this._state = { style: { display: 'flex' }, textContent: '' };
    this.shadowRoot = null;
  }
  attachShadow() {
    this.shadowRoot = {
      innerHTML: '',
      querySelector: (selector) => (selector === 'video' ? this._video : this._state),
    };
    return this.shadowRoot;
  }
  setAttribute(name, value) {
    this._attrs.set(name, String(value));
  }
  getAttribute(name) {
    return this._attrs.has(name) ? this._attrs.get(name) : null;
  }
  removeAttribute(name) {
    this._attrs.delete(name);
  }
}

const registry = new Map();
globalThis.HTMLElement = FakeHTMLElement;
globalThis.CustomEvent = class CustomEvent {
  constructor(type, init = {}) {
    this.type = type;
    this.detail = init.detail;
    this.bubbles = Boolean(init.bubbles);
  }
};
globalThis.customElements = {
  get: (name) => registry.get(name),
  define: (name, ctor) => registry.set(name, ctor),
};
globalThis.document = { fullscreenElement: null };

let createdCoordinators = [];
let supportedMimes = new Set(['video/mp4; codecs="avc1.640028"']);
globalThis.MediaSource = {
  isTypeSupported: (mime) => supportedMimes.has(mime),
};

class FakeCoordinator {
  constructor(video, options) {
    this.video = video;
    this.options = options;
    this.enqueued = [];
    this.resets = 0;
    this.disposed = false;
    this.stream = {
      trim() {},
      bufferedRanges: () => [],
      clearBuffer: async () => {},
    };
    createdCoordinators.push(this);
  }
  async enqueue(recording) {
    if (recording.codecFingerprint !== this.options.codecFingerprint) {
      throw new Error('Incompatible recording codec configuration');
    }
    this.enqueued.push(recording);
    await this.options.fetchFragment(recording, new AbortController().signal);
    return { start: 0, end: 10, gapSeconds: 0 };
  }
  async reset() {
    this.resets++;
  }
  seekTo(seconds) {
    this.video.currentTime = seconds;
  }
  dispose() {
    this.disposed = true;
  }
}

globalThis.window = {
  MediaSource: globalThis.MediaSource,
  AegivueTimelineFragmentCoordinator: FakeCoordinator,
};
await import('../web/timeline_lookahead.js');
await import('../web/timeline_stream_element.js');

const ElementClass = customElements.get('aegivue-timeline-stream-player');

const settle = async () => {
  for (let i = 0; i < 15; i++) await Promise.resolve();
};

test('loads profile, initializes coordinator, and maps playback across recording boundaries', async () => {
  createdCoordinators = [];
  const fetchedUrls = [];
  globalThis.fetch = async (url) => {
    fetchedUrls.push(String(url));
    if (String(url).endsWith('/fragment/profile')) {
      return {
        ok: true,
        status: 200,
        json: async () => ({
          recordingId: 'rec-1',
          codecFingerprint: 'fp-1',
          mimeType: 'video/mp4; codecs="avc1.640028"',
          videoTrackId: 1,
          hasAudio: false,
        }),
      };
    }
    return { ok: true, status: 200 };
  };

  const el = new ElementClass();
  el.isConnected = true;
  el.connectedCallback();

  const events = [];
  el.addEventListener('aegivue-playback', () => {
    events.push({
      phase: el.getAttribute('playback-phase'),
      time: Number(el.getAttribute('current-time')),
      recordingId: el.getAttribute('active-recording-id'),
    });
  });

  await el.configureTimeline({
    originUtcMs: Date.parse('2026-10-18T12:00:00Z'),
    initialSeconds: 2,
    autoplay: true,
    intervals: [
      {
        recordingId: 'rec-1',
        startTime: '2026-10-18T12:00:00Z',
        endTime: '2026-10-18T12:00:10Z',
        profileUrl: '/api/v1/recordings/rec-1/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-1/fragment/measured',
      },
      {
        recordingId: 'rec-2',
        startTime: '2026-10-18T12:00:10Z',
        endTime: '2026-10-18T12:00:20Z',
        profileUrl: '/api/v1/recordings/rec-2/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-2/fragment/measured',
      },
    ],
  });
  await settle();

  assert.equal(createdCoordinators.length, 1);
  assert(fetchedUrls.includes('/api/v1/recordings/rec-1/fragment/profile'));
  assert.equal(el._video.playCalls, 1);

  // Advance playback into second recording without recreating coordinator
  el._video.currentTime = 13.5;
  el._video.paused = false;
  el.lastTimeUpdate = 0;
  el._video.dispatchEvent({ type: 'timeupdate' });
  await settle();

  const last = events.at(-1);
  assert.equal(last.recordingId, 'rec-2');
  assert.equal(last.time, 3.5);
  assert.equal(last.phase, 'playing');

  el.disconnectedCallback();
  assert.equal(createdCoordinators[0].disposed, true);
});

test('emits aegivue-timeline-fallback when profile returns 422 unsupported media', async () => {
  createdCoordinators = [];
  globalThis.fetch = async () => ({
    ok: false,
    status: 422,
    json: async () => ({ code: 'UNSUPPORTED_MEDIA' }),
  });

  const el = new ElementClass();
  el.isConnected = true;
  el.connectedCallback();
  const fallbacks = [];
  el.addEventListener('aegivue-timeline-fallback', () => {
    fallbacks.push(el.getAttribute('fallback-reason'));
  });

  await el.configureTimeline({
    originUtcMs: Date.parse('2026-10-18T12:00:00Z'),
    initialSeconds: 0,
    autoplay: false,
    intervals: [
      {
        recordingId: 'rec-bad',
        startTime: '2026-10-18T12:00:00Z',
        endTime: '2026-10-18T12:00:10Z',
        profileUrl: '/api/v1/recordings/rec-bad/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-bad/fragment/measured',
      },
    ],
  });

  assert.equal(fallbacks.length, 1);
  assert.match(fallbacks[0], /profile|unsupported/i);
  assert.equal(createdCoordinators.length, 0);
  el.disconnectedCallback();
});

test('emits aegivue-timeline-fallback on codec discontinuity at next recording', async () => {
  createdCoordinators = [];
  globalThis.fetch = async (url) => {
    if (String(url).includes('rec-1/fragment/profile')) {
      return {
        ok: true,
        status: 200,
        json: async () => ({
          recordingId: 'rec-1',
          codecFingerprint: 'fp-1',
          mimeType: 'video/mp4; codecs="avc1.640028"',
          videoTrackId: 1,
          hasAudio: false,
        }),
      };
    }
    if (String(url).includes('rec-2/fragment/profile')) {
      return {
        ok: true,
        status: 200,
        json: async () => ({
          recordingId: 'rec-2',
          codecFingerprint: 'fp-different',
          mimeType: 'video/mp4; codecs="avc1.640028"',
          videoTrackId: 1,
          hasAudio: false,
        }),
      };
    }
    return { ok: true, status: 200 };
  };

  const el = new ElementClass();
  el.isConnected = true;
  el.connectedCallback();
  const fallbacks = [];
  el.addEventListener('aegivue-timeline-fallback', () => {
    fallbacks.push(el.getAttribute('fallback-reason'));
  });

  await el.configureTimeline({
    originUtcMs: Date.parse('2026-10-18T12:00:00Z'),
    initialSeconds: 5,
    autoplay: false,
    intervals: [
      {
        recordingId: 'rec-1',
        startTime: '2026-10-18T12:00:00Z',
        endTime: '2026-10-18T12:00:10Z',
        profileUrl: '/api/v1/recordings/rec-1/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-1/fragment/measured',
      },
      {
        recordingId: 'rec-2',
        startTime: '2026-10-18T12:00:10Z',
        endTime: '2026-10-18T12:00:20Z',
        profileUrl: '/api/v1/recordings/rec-2/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-2/fragment/measured',
      },
    ],
  });
  await settle();

  // Trigger prefetch of rec-2
  el._video.currentTime = 8;
  el.lastTimeUpdate = 0;
  el._video.dispatchEvent({ type: 'timeupdate' });
  await settle();

  assert.equal(fallbacks.length, 1);
  assert.match(fallbacks[0], /codec|discontinuity|incompatible/i);
  el.disconnectedCallback();
});

test('merges tiny recording tails into the previous chunk and skips sub-100ms slivers', () => {
  const el = new ElementClass();
  const originMs = Date.parse('2026-10-18T12:00:00Z');
  const intervals = el._normalizeIntervals(
    [
      {
        recordingId: 'rec-60s',
        startTime: '2026-10-18T12:00:00.000Z',
        endTime: '2026-10-18T12:01:00.017Z',
        profileUrl: '/api/v1/recordings/rec-60s/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-60s/fragment/measured',
      },
      {
        recordingId: 'rec-overlap-sliver',
        startTime: '2026-10-18T12:01:00.000Z',
        endTime: '2026-10-18T12:01:00.060Z',
        profileUrl: '/api/v1/recordings/rec-overlap-sliver/fragment/profile',
        fragmentUrl: '/api/v1/recordings/rec-overlap-sliver/fragment/measured',
      },
    ],
    originMs,
  );

  const playlist = el._buildPlaylist(intervals, 10);
  assert.equal(playlist.length, 6);
  assert.equal(playlist.at(-1).recording.startSeconds, 50);
  assert.equal(playlist.at(-1).recording.durationSeconds, 10.017);
  for (const item of playlist) {
    assert(item.recording.durationSeconds >= 0.1, 'Every fragment must satisfy API min 0.1s');
    assert(item.recording.durationSeconds <= 30, 'Every fragment must satisfy API max 30s');
  }
});
