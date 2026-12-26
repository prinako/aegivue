# Scaling limits and multi-camera bottlenecks

This document records the current architectural limits and known bottlenecks when scaling Aegivue from a small home-lab deployment (1–10 cameras) to large deployments (such as 50–100+ cameras), along with concrete remediation plans.

## Current hardcoded limits and resource profile

| Component | Current limit / behavior | Source |
| --- | --- | --- |
| Live publishing (`aegivue-media`) | 1 always-on FFmpeg RTSP-push process per enabled camera, even with 0 viewers | `crates/media-engine/src/live.rs` |
| Recording (`aegivue-media`) | 1 always-on FFmpeg process per camera (`-c copy`) | `crates/media-engine/src/recording/recorder.rs`, `prebuffer.rs` |
| Motion detection (`aegivue-media`) | +1 FFmpeg **decoding** process per motion-enabled camera | `crates/media-engine/src/motion/detector.rs` |
| Media engine PostgreSQL pool | `max_connections(5)` (retention pool: `4`) | `crates/media-engine/src/main.rs`, `retention.rs` |
| API PostgreSQL pool | `max: 10` | `apps/api/src/database/plugin.ts` |
| Timeline interval endpoint | Hard cap of `5,000` intervals (`HTTP 422 TIMELINE_RESULT_LIMIT`) | `apps/api/src/modules/recordings/routes.ts` |
| Fragment remux concurrency | `4` concurrent FFmpeg remuxes for `/fragment`, `4` for `/fragment/measured` | `apps/api/src/modules/recordings/fragmented-media.ts`, `measured-fragment.ts` |
| Timeline simultaneous players | `4` active cameras per browser workspace | `apps/web/lib/features/recordings/presentation/view_models/recording_timeline_view_model.dart` |
| Live view grid | Virtualized `GridView.builder`, max `4` columns (~8–16 visible players) | `apps/web/lib/features/cameras/presentation/live_view_page.dart` |
| Camera status loading | Individual `GET /api/v1/cameras/:id/status` requests, batched 4 at a time | `apps/web/lib/features/cameras/data/camera_repository.dart` |

## What happens at 100 cameras today

1. **200–300 always-on FFmpeg processes on one media-engine host:**
   - Every enabled camera spawns a recording FFmpeg and a live-publishing FFmpeg (plus a decoding FFmpeg if motion detection is enabled).
   - At 100 cameras, FFmpeg + MediaMTX memory typically reaches **6–18+ GB RAM**, LAN ingress reaches **~500 Mbps** (assuming ~4 Mbps main + ~1 Mbps substream), and continuous disk writes reach **~50 MB/s**.
   - Enabling frame-difference motion detection across 100 cameras requires 100 concurrent software video decoders and will saturate a typical single-host CPU unless constrained to low-resolution, low-FPS substreams or distributed across workers.
2. **24-hour Timeline fails immediately with `HTTP 422`:**
   - At default 60-second segments, 1 camera produces `1,440` rows/day; 100 cameras produce **`144,000` rows/day**.
   - Opening the 24-hour Timeline with **All cameras** exceeds the `5,000`-row guard (`TIMELINE_RESULT_LIMIT`) and requires narrowing the camera or date filter.
3. **Database connection and rollover spikes:**
   - Every 60 seconds, 100 cameras finalize MP4 segments and insert catalog rows through a `5`-connection pool in `aegivue-media`. Synchronized rollovers amplify disk fsync and DB lock contention.
4. **Multi-viewer timeline remux contention (`HTTP 503`):**
   - `/fragment/measured` caps concurrency at `4` FFmpeg processes per API instance. A single viewer playing 4 cameras uses the full cap; 2+ concurrent viewers will trigger `503 REMUX_BUSY` and lookahead backoff latency.
5. **Slow dashboard camera status refresh:**
   - Refreshing 100 cameras issues 100 separate `/api/v1/cameras/:id/status` requests (25 sequential batches of 4).
6. **Live grid scroll churn:**
   - Although `GridView.builder` avoids mounting all 100 WebRTC players simultaneously, rapid scrolling creates and tears down WHEP/LL-HLS sessions quickly, and ~12–16 simultaneous visible streams can still hit browser hardware-decoder limits.

## Prioritized remediation plan

### P0 — High impact, unblocks 50–100+ cameras

1. **On-demand live publishing (eliminate idle live FFmpeg processes)**
   - Stop spawning always-on `live.rs` FFmpeg processes for unwatched cameras.
   - Either configure MediaMTX `sourceOnDemand` paths (or media-engine viewer-driven publishing with an idle timeout) so only actively viewed cameras consume live FFmpeg + MediaMTX resources.
   - *Expected impact:* Cuts FFmpeg process count by ~50% (100 processes eliminated at 100 cameras) and dramatically lowers MediaMTX CPU/RAM.

2. **Server-side timeline coverage aggregation**
   - Add an aggregated coverage mode (e.g., `GET /api/v1/recordings/timeline/coverage` or `granularity=coverage|segments`) that merges contiguous/overlapping intervals in PostgreSQL for 24h and 6h views, only fetching raw segment rows when zoomed into 1h or starting playback for selected cameras.
   - *Expected impact:* Reduces 24h payload for 100 cameras from `144,000` rows to a few hundred coverage spans and eliminates `422 TIMELINE_RESULT_LIMIT` on overview screens.

3. **Bulk camera runtime status endpoint**
   - Add `GET /api/v1/cameras/status` (and matching `aegivue-media` internal bulk endpoint) returning runtime status for all cameras in one round trip instead of N per-camera requests.
   - *Expected impact:* Replaces 100 HTTP calls (25 batches) with 1 request.

### P1 — Stability and multi-viewer concurrency

4. **Configurable DB pool sizes & staggered segment rollovers**
   - Expose `AEGIVUE_DB_MAX_CONNECTIONS` for both `aegivue-api` and `aegivue-media` (defaulting safely for small hosts while scaling up for 50–100+ cameras).
   - Add per-camera startup/rollover jitter in `aegivue-media` so 100 cameras do not finalize MP4 files and hit disk/DB on the same second.

5. **Configurable fragment remux concurrency & caching**
   - Make `maxConcurrent` for `/fragment` and `/fragment/measured` configurable via environment variables (e.g., `AEGIVUE_REMUX_MAX_CONCURRENT`) and add a bounded short-lived fragment cache (or disk/tmpfs cache) so multiple viewers watching the same recording window do not spawn duplicate FFmpeg processes.

6. **Live grid viewport cap & pagination / camera groups**
   - Add camera groups/pages or a configurable per-page live grid cap (e.g., 4 / 9 / 16 tiles per page) with debounced player attach on scroll to prevent WebRTC session churn and browser decoder exhaustion.

### P2 — Horizontal scaling (100+ cameras with motion / AI)

7. **Multi-node media-engine sharding**
   - Partition camera reconciliation across multiple `aegivue-media` replicas (e.g., by node/shard assignment in PostgreSQL) so recording, motion decoding, and disk I/O scale horizontally beyond a single host.
   - Route internal control requests (`start`/`stop`/`status`) and MediaMTX publishing per camera shard.
