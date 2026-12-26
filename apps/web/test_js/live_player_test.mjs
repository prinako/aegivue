import assert from 'node:assert/strict';
import test from 'node:test';

const elements = new Map();

globalThis.HTMLElement = class {
  attachShadow() {
    this.shadowRoot = {};
  }
};
globalThis.customElements = {
  define(name, element) {
    elements.set(name, element);
  },
  get(name) {
    return elements.get(name);
  },
};
globalThis.window = {
  location: { origin: 'http://localhost' },
  RTCPeerConnection: true,
};

await import('../web/live_player.js');

const LivePlayer = elements.get('aegivue-live-player');

test('WHEP POST is abortable', async () => {
  const player = new LivePlayer();
  player.video = {};
  player.generation = 1;
  globalThis.RTCPeerConnection = FakePeer;

  let postOptions;
  globalThis.fetch = async (_url, options) => {
    postOptions = options;
    return response();
  };

  await player.startWebRtc('front-door', 1);

  assert.ok(postOptions.signal instanceof AbortSignal);
});

test('WHEP timeout covers a stalled response body', async () => {
  const player = new LivePlayer();
  globalThis.fetch = async (_url, options) => ({
    ...response(),
    text: () => new Promise((_resolve, reject) => {
      options.signal.addEventListener('abort', () => reject(options.signal.reason));
    }),
  });

  await assert.rejects(
    player.fetchResponseTextWithTimeout('/whep', { method: 'POST' }, 5),
  );
});

test('stopping the player aborts an in-flight WHEP request', async () => {
  const player = new LivePlayer();
  player.video = null;
  player.generation = 1;
  globalThis.RTCPeerConnection = FakePeer;

  let requestSignal;
  globalThis.fetch = (_url, options) => {
    requestSignal = options.signal;
    return new Promise((_resolve, reject) => {
      options.signal.addEventListener('abort', () => reject(options.signal.reason));
    });
  };

  const starting = player.startWebRtc('front-door', 1);
  while (requestSignal == null) await Promise.resolve();
  player.stop();
  const settled = await Promise.race([
    starting.then(() => true, () => true),
    new Promise((resolve) => setTimeout(() => resolve(false), 20)),
  ]);

  assert.equal(requestSignal.aborted, true);
  assert.equal(settled, true);
});

test('a stale WHEP response deletes the server session', async () => {
  const player = new LivePlayer();
  player.video = {};
  player.generation = 1;
  globalThis.RTCPeerConnection = FakePeer;

  let completePost;
  const deleted = [];
  globalThis.fetch = (url, options) => {
    if (options.method === 'DELETE') {
      deleted.push(url);
      return Promise.resolve(response());
    }
    return new Promise((resolve) => {
      completePost = resolve;
    });
  };

  const starting = player.startWebRtc('front-door', 1);
  while (completePost == null) await Promise.resolve();
  player.generation = 2;
  completePost(response());
  await starting;
  await Promise.resolve();

  assert.deepEqual(deleted, ['/webrtc/front-door/whep/session-1']);
  assert.equal(player.whepSession, null);
});

test('cleanupPeer sends WHEP DELETE before closing the peer connection', async () => {
  const player = new LivePlayer();
  const order = [];
  let finishDelete;
  globalThis.fetch = (url, options) => {
    order.push(`${options.method}:${url}`);
    return new Promise((resolve) => {
      finishDelete = resolve;
    });
  };
  player.peer = {
    ontrack: () => {},
    onconnectionstatechange: () => {},
    close() {
      order.push('peer.close');
    },
  };
  player.whepSession = '/webrtc/front-door/whep/session-1';

  player.cleanupPeer();

  assert.deepEqual(order, ['DELETE:/webrtc/front-door/whep/session-1']);
  assert.equal(player.peer, null);
  assert.equal(player.whepSession, null);

  finishDelete({ ok: true, status: 200 });
  await Promise.resolve();
  await Promise.resolve();

  assert.deepEqual(order, [
    'DELETE:/webrtc/front-door/whep/session-1',
    'peer.close',
  ]);
});

test('cleanupPeer closes the peer after timeout if WHEP DELETE stalls', async () => {
  const player = new LivePlayer();
  let closed = 0;
  globalThis.fetch = () => new Promise(() => {});
  player.peer = {
    close() {
      closed++;
    },
  };
  player.whepSession = '/webrtc/front-door/whep/session-1';

  player.cleanupPeer(10);
  assert.equal(closed, 0);

  await new Promise((resolve) => setTimeout(resolve, 25));
  assert.equal(closed, 1);
});

test('cleanupPeer closes the peer immediately when no WHEP session exists', () => {
  const player = new LivePlayer();
  let closed = 0;
  player.peer = {
    close() {
      closed++;
    },
  };
  player.whepSession = null;

  player.cleanupPeer();
  assert.equal(closed, 1);
  assert.equal(player.peer, null);
});

test('resolveWhepSessionPath avoids duplicating /webrtc prefix', () => {
  const player = new LivePlayer();
  assert.equal(
    player.resolveWhepSessionPath('/front-door/whep/session-1'),
    '/webrtc/front-door/whep/session-1',
  );
  assert.equal(
    player.resolveWhepSessionPath('/webrtc/front-door/whep/session-1'),
    '/webrtc/front-door/whep/session-1',
  );
});

test('pauses playback when the document becomes hidden and resumes when visible again', async () => {
  const doc = createFakeDocument();
  globalThis.document = doc;
  const previousObserver = globalThis.IntersectionObserver;
  globalThis.IntersectionObserver = undefined;

  const player = createConnectedPlayer('front-door');
  const events = [];
  player.start = () => events.push('start');
  player.stop = () => events.push('stop');

  try {
    player.connectedCallback();
    assert.deepEqual(events, ['start']);

    doc.setHidden(true);
    assert.deepEqual(events, ['start', 'stop']);

    doc.setHidden(false);
    assert.deepEqual(events, ['start', 'stop', 'start']);

    player.disconnectedCallback();
    assert.equal(doc.listenerCount('visibilitychange'), 0);
  } finally {
    globalThis.IntersectionObserver = previousObserver;
    delete globalThis.document;
  }
});

test('waits for intersection visibility and stops when scrolled out of view', async () => {
  const doc = createFakeDocument();
  globalThis.document = doc;
  const observerHarness = createFakeIntersectionObserver();
  const previousObserver = globalThis.IntersectionObserver;
  globalThis.IntersectionObserver = observerHarness.Observer;

  const player = createConnectedPlayer('front-door');
  const events = [];
  player.start = () => events.push('start');
  player.stop = () => events.push('stop');

  try {
    player.connectedCallback();
    assert.deepEqual(events, []);
    assert.equal(observerHarness.observed.length, 1);

    observerHarness.emit(player, false);
    assert.deepEqual(events, []);

    observerHarness.emit(player, true);
    assert.deepEqual(events, ['start']);

    observerHarness.emit(player, false);
    assert.deepEqual(events, ['start', 'stop']);

    player.disconnectedCallback();
    assert.equal(observerHarness.disconnected, 1);
  } finally {
    globalThis.IntersectionObserver = previousObserver;
    delete globalThis.document;
  }
});

function createConnectedPlayer(cameraId) {
  const player = new LivePlayer();
  player.isConnected = true;
  player.getAttribute = (name) => (name === 'camera-id' ? cameraId : null);
  player.render = () => {
    player.video = {
      pause() {},
      removeAttribute() {},
      load() {},
    };
    player.state = { style: {}, textContent: '' };
  };
  return player;
}

function createFakeDocument() {
  const listeners = new Map();
  return {
    hidden: false,
    addEventListener(type, listener) {
      if (!listeners.has(type)) listeners.set(type, new Set());
      listeners.get(type).add(listener);
    },
    removeEventListener(type, listener) {
      listeners.get(type)?.delete(listener);
    },
    listenerCount(type) {
      return listeners.get(type)?.size ?? 0;
    },
    setHidden(value) {
      this.hidden = value;
      for (const listener of listeners.get('visibilitychange') ?? []) {
        listener();
      }
    },
  };
}

function createFakeIntersectionObserver() {
  const observed = [];
  let callback = null;
  let disconnected = 0;

  class Observer {
    constructor(cb) {
      callback = cb;
    }
    observe(target) {
      observed.push(target);
    }
    disconnect() {
      disconnected++;
    }
  }

  return {
    Observer,
    observed,
    get disconnected() {
      return disconnected;
    },
    emit(target, isIntersecting) {
      callback?.([{ target, isIntersecting }]);
    },
  };
}

class FakePeer {
  constructor() {
    this.iceGatheringState = 'complete';
    this.localDescription = { sdp: 'offer' };
  }

  addTransceiver() {}

  async createOffer() {
    return this.localDescription;
  }

  async setLocalDescription(description) {
    this.localDescription = description;
  }

  async setRemoteDescription() {}

  close() {}
}

function response() {
  return {
    ok: true,
    status: 201,
    headers: { get: () => '/front-door/whep/session-1' },
    text: async () => 'answer',
  };
}
