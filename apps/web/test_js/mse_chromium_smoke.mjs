import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { chromium, firefox } from 'playwright';

const browserName = (process.env.AEGIVUE_MSE_BROWSER ?? 'chrome').toLowerCase();
const root = resolve('apps/web/web');
const temporary = mkdtempSync(join(tmpdir(), 'aegivue-browser-mse-'));

const makeRecording = (name, tone, { withAudio = false } = {}) => {
  const file = join(temporary, name);
  const args = [
    '-y', '-hide_banner', '-loglevel', 'error', '-nostdin',
    '-f', 'lavfi', '-i', `color=c=${tone}:s=160x90:r=10:d=2`,
  ];
  if (withAudio) {
    args.push('-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000:duration=2');
  } else {
    args.push('-an');
  }
  args.push(
    '-c:v', 'libx264', '-profile:v', 'baseline', '-level:v', '3.0',
    '-pix_fmt', 'yuv420p', '-g', '10', '-keyint_min', '10', '-sc_threshold', '0',
    '-bf', '0',
  );
  if (withAudio) {
    args.push('-c:a', 'aac', '-b:a', '64k', '-shortest');
  }
  args.push('-movflags', 'frag_keyframe+empty_moov+default_base_moof', '-f', 'mp4', file);
  const result = spawnSync('ffmpeg', args, { encoding: 'utf8', timeout: 30000 });
  if (result.status !== 0) throw new Error(`FFmpeg failed: ${result.stderr}`);
  return file;
};

async function launchBrowser() {
  if (browserName === 'firefox') {
    return firefox.launch({
      headless: true,
      firefoxUserPrefs: { 'media.autoplay.default': 0 },
    });
  }
  return chromium.launch({
    channel: 'chrome',
    headless: true,
    args: ['--autoplay-policy=no-user-gesture-required'],
  });
}

let server;
let browser;
try {
  const first = makeRecording('first.mp4', 'black');
  const second = makeRecording('second.mp4', 'blue');
  const firstAv = makeRecording('first-av.mp4', 'black', { withAudio: true });
  const secondAv = makeRecording('second-av.mp4', 'blue', { withAudio: true });
  const routes = new Map([
    ['/mse_continuity_harness.html', join(root, 'mse_continuity_harness.html')],
    ['/timeline_stream_player.js', join(root, 'timeline_stream_player.js')],
    ['/timeline_fragment_coordinator.js', join(root, 'timeline_fragment_coordinator.js')],
    ['/timeline_lookahead.js', join(root, 'timeline_lookahead.js')],
    ['/first.mp4', first],
    ['/second.mp4', second],
    ['/first-av.mp4', firstAv],
    ['/second-av.mp4', secondAv],
  ]);
  server = createServer((req, res) => {
    const file = routes.get(req.url?.split('?')[0]);
    if (!file) { res.writeHead(404); res.end(); return; }
    res.setHeader('Content-Type', file.endsWith('.js') ? 'text/javascript'
      : file.endsWith('.html') ? 'text/html' : 'video/mp4');
    res.end(readFileSync(file));
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  const address = server.address();
  assert(address && typeof address !== 'string');

  browser = await launchBrowser();
  const page = await browser.newPage();
  page.on('pageerror', (e) => console.error('Browser error:', e));
  await page.goto(`http://127.0.0.1:${address.port}/mse_continuity_harness.html`);

  const supported = await page.evaluate(() => ({
    mse: typeof MediaSource !== 'undefined',
    h264: typeof MediaSource !== 'undefined' && MediaSource.isTypeSupported('video/mp4; codecs="avc1.42C01E"'),
    h264Aac: typeof MediaSource !== 'undefined' && MediaSource.isTypeSupported('video/mp4; codecs="avc1.42C01E, mp4a.40.2"'),
    userAgent: navigator.userAgent,
  }));
  console.log(`Browser (${browserName}) codec capabilities:`, supported);
  assert.equal(supported.h264, true, `${browserName} must support H.264 MSE`);
  assert.equal(supported.h264Aac, true, `${browserName} must support H.264+AAC MSE`);

  const videoResult = await page.evaluate(async () => window.runMseContinuity({
    mimeType: 'video/mp4; codecs="avc1.42C01E"',
    fragments: [
      { url: '/first.mp4', timestampOffset: 0, appendWindowStart: 0, appendWindowEnd: 2 },
      { url: '/second.mp4', timestampOffset: 2, appendWindowStart: 2, appendWindowEnd: 4 },
    ],
    expectedBoundary: 2,
  }));
  assert.equal(videoResult.passed, true);
  assert.equal(videoResult.sourceBufferCount, 1);
  assert(videoResult.finalTime > 2.25);

  const avResult = await page.evaluate(async () => window.runMseContinuity({
    mimeType: 'video/mp4; codecs="avc1.42C01E, mp4a.40.2"',
    fragments: [
      { url: '/first-av.mp4', timestampOffset: 0, appendWindowStart: 0, appendWindowEnd: 2 },
      { url: '/second-av.mp4', timestampOffset: 2, appendWindowStart: 2, appendWindowEnd: 4 },
    ],
    expectedBoundary: 2,
  }));
  assert.equal(avResult.passed, true);
  assert.equal(avResult.sourceBufferCount, 1);
  assert(avResult.finalTime > 2.25);

  const gapResetResult = await page.evaluate(async () => window.runMseResetAndGapCheck({
    mimeType: 'video/mp4; codecs="avc1.42C01E"',
    firstUrl: '/first.mp4',
    secondUrl: '/second.mp4',
    gapStart: 2,
    gapEnd: 5,
    secondEnd: 7,
  }));
  assert.equal(gapResetResult.passed, true);
  assert.equal(gapResetResult.sourceBufferCount, 1);
  assert.equal(gapResetResult.rangesWithGap.length, 2, 'Wall-clock gap must remain disjoint in SourceBuffer');
  assert(gapResetResult.rangesWithGap[1].start >= 4.9);
  assert.equal(gapResetResult.rangesAfterClear.length, 0);
  assert(gapResetResult.finalTime > 0.25);

  console.log(`MSE continuity smoke suite (${browserName}) passed:`, {
    videoResult,
    avResult,
    gapResetResult,
  });
} finally {
  await browser?.close();
  await new Promise((done) => server ? server.close(done) : done());
  rmSync(temporary, { recursive: true, force: true });
}
