import assert from 'node:assert/strict';
import test from 'node:test';
globalThis.window = {};
await import('../web/timeline_lookahead.js');
const Lookahead = window.AegivueTimelineLookahead;
const settle = async () => { for (let i = 0; i < 6; i++) await Promise.resolve(); };
test('prefetches windows only within bounded lookahead', async () => {
  const calls = [];
  const coordinator = { enqueue: async (r) => calls.push(r.id), stream: { trim: () => {} } };
  const scheduler = new Lookahead(coordinator, { aheadSeconds: 5 });
  scheduler.setPlaylist([{ start: 10, end: 20, recording: { id: 'a' } },
    { start: 20, end: 30, recording: { id: 'b' } }]);
  scheduler.tick(0);
  await settle();
  assert.deepEqual(calls, []);
  scheduler.tick(6);
  await settle();
  assert.deepEqual(calls, ['a']);
  scheduler.tick(16);
  await settle();
  assert.deepEqual(calls, ['a', 'b']);
  scheduler.dispose();
});
test('rejects invalid playlist and avoids fetching when disposed', async () => {
  const calls = [];
  const scheduler = new Lookahead({ enqueue: async (r) => calls.push(r) });
  assert.throws(() => scheduler.setPlaylist([{ start: 3, end: 2, recording: {} }]), RangeError);
  scheduler.setPlaylist([{ start: 0, end: 10, recording: { id: 1 } }]);
  scheduler.dispose();
  scheduler.tick(1);
  await settle();
  assert.equal(calls.length, 0);
});

test('seek resets coordinator, cancels in-flight fetch, and restarts prefetch at target', async () => {
  const calls = [];
  let resets = 0;
  let releaseFirst;
  const coordinator = {
    enqueue: async (r) => {
      calls.push(r.id);
      if (r.id === 'b') {
        await new Promise((resolve) => { releaseFirst = resolve; });
      }
    },
    reset: async () => { resets++; },
    seekTo: () => {},
    stream: { trim: () => {} },
  };
  const scheduler = new Lookahead(coordinator, { aheadSeconds: 5 });
  scheduler.setPlaylist([
    { start: 0, end: 10, recording: { id: 'a' } },
    { start: 20, end: 30, recording: { id: 'b' } },
  ]);

  scheduler.tick(18);
  await settle();
  assert.deepEqual(calls, ['b']);

  await scheduler.seek(2);
  releaseFirst();
  await settle();

  assert.equal(resets, 1);
  scheduler.tick(2);
  await settle();
  assert.deepEqual(calls, ['b', 'a']);
  scheduler.dispose();
});

test('resolvePlaybackPosition reports explicit wall-clock gaps without compressing time', () => {
  const scheduler = new Lookahead({ enqueue: async () => {} });
  scheduler.setPlaylist([
    { start: 0, end: 10, recording: { id: 'a' } },
    { start: 25, end: 35, recording: { id: 'b' } },
  ]);

  assert.deepEqual(scheduler.resolvePlaybackPosition(5), {
    inGap: false,
    ended: false,
    item: { start: 0, end: 10, recording: { id: 'a' } },
  });
  assert.deepEqual(scheduler.resolvePlaybackPosition(12), {
    inGap: true,
    ended: false,
    gapStart: 10,
    gapEnd: 25,
    nextPlayhead: 25,
    nextItem: { start: 25, end: 35, recording: { id: 'b' } },
  });
  assert.deepEqual(scheduler.resolvePlaybackPosition(40), {
    inGap: false,
    ended: true,
  });
  scheduler.dispose();
});

test('skips past permanent 4xx fragment errors instead of retrying forever', async () => {
  const calls = [];
  const errors = [];
  const coordinator = {
    enqueue: async (r) => {
      calls.push(r.id);
      if (r.id === 'bad') {
        const err = new Error('Fragment request failed (HTTP 400)');
        err.status = 400;
        throw err;
      }
    },
    stream: { trim: () => {} },
  };
  const scheduler = new Lookahead(coordinator, {
    aheadSeconds: 20,
    onError: (e) => errors.push(e.message),
  });
  scheduler.setPlaylist([
    { start: 0, end: 10, recording: { id: 'bad' } },
    { start: 10, end: 20, recording: { id: 'good' } },
  ]);

  scheduler.tick(0);
  await settle();
  scheduler.tick(1);
  await settle();

  assert.deepEqual(calls, ['bad', 'good']);
  assert.equal(errors.length, 1);
  scheduler.dispose();
});

test('backs off transient 503 errors instead of hammering every tick', async () => {
  const calls = [];
  let now = 1000;
  const coordinator = {
    enqueue: async (r) => {
      calls.push(r.id);
      const err = new Error('Fragment request failed (HTTP 503)');
      err.status = 503;
      throw err;
    },
    stream: { trim: () => {} },
  };
  const scheduler = new Lookahead(coordinator, {
    aheadSeconds: 20,
    now: () => now,
  });
  scheduler.setPlaylist([{ start: 0, end: 10, recording: { id: 'busy' } }]);

  scheduler.tick(0);
  await settle();
  assert.deepEqual(calls, ['busy']);

  // Immediate next tick within backoff window must not retry
  now += 200;
  scheduler.tick(0.2);
  await settle();
  assert.deepEqual(calls, ['busy']);

  // After backoff expires, retry is allowed
  now += 1500;
  scheduler.tick(1.7);
  await settle();
  assert.deepEqual(calls, ['busy', 'busy']);
  scheduler.dispose();
});
