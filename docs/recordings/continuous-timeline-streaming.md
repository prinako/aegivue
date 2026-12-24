# Continuous timeline streaming — implementation contract

## Current media compatibility

Aegivue currently records independent `.mp4` files via FFmpeg's segment
muxer, using `-reset_timestamps 1` and `-movflags +faststart` (see
`crates/media-engine/src/recording/recorder.rs`). These MP4 files cannot be
directly appended into a browser `MediaSource` as-is. The existing recording
player and Grid view must keep using the single-file playback URL.

## Client & Flutter integration

- `apps/web/web/timeline_stream_player.js` (`AegivueTimelineStream`) owns a persistent MSE `SourceBuffer` with serialized appends, single-retry `QuotaExceededError` eviction, bounded behind/ahead trimming, and `clearBuffer()` reset.
- `apps/web/web/timeline_fragment_coordinator.js` (`AegivueTimelineFragmentCoordinator`) consumes `/api/v1/recordings/:id/fragment/measured`, checks server-verified `codecFingerprint`, applies `timestampOffset`/`appendWindow*`, and supports per-generation `reset()` aborting in-flight fetches.
- `apps/web/web/timeline_lookahead.js` (`AegivueTimelineLookahead`) prefetches bounded lookahead windows, cancels/resets on `seek()`, and reports explicit wall-clock gaps via `resolvePlaybackPosition()` without compressing time.
- `apps/web/web/timeline_stream_element.js` (`<aegivue-timeline-stream-player>`) wraps the stack as a custom element loaded by `apps/web/web/index.html`, fetching server-verified codec metadata from `GET /api/v1/recordings/:id/fragment/profile`.
- `apps/web/lib/features/recordings/presentation/widgets/timeline_stream_player.dart` integrates `<aegivue-timeline-stream-player>` into `RecordingTimelineWidget`, retaining one persistent video element per active camera across contiguous recording boundaries and automatically falling back to single-file `AegivueRecordingPlayer` when MSE/codec is unsupported or a codec discontinuity occurs. The Grid view remains unchanged on single-file playback.

## Delivery API

- `GET /api/v1/recordings/:id/fragment/profile` probes finalized MP4 recordings with `ffprobe` (bounded in-memory cache) and returns server-verified `{ recordingId, codecFingerprint, mimeType, videoTrackId, hasAudio }`, failing closed with HTTP `422 UNSUPPORTED_MEDIA` when decoder extradata or an MSE-compatible H.264/AAC codec is unavailable.
- `GET /api/v1/recordings/:id/fragment/measured` remuxes bounded fMP4 windows (`-c copy`, ≤32 MB, up to 4 concurrent remuxes) and returns exact per-track presentation timings in `X-Recording-Timing-Base64`.
- `GET /api/v1/recordings/:id/fragment` streams raw bounded fMP4 responses (`-c copy`, up to 4 concurrent remuxes).

## Remaining follow-up

- Validate against real consecutive camera MP4s using `apps/web/test_js/mse_real_recordings.mjs` (both Chrome and Firefox) once representative recordings are available.
- Integrate MediaMTX LL-HLS live-edge handoff as a separate follow-up phase; do not mix incompatible media pipelines into one SourceBuffer.
