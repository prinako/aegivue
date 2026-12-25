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
