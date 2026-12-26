# Bounded lookahead scheduler

`AegivueTimelineLookahead` queues at most one fragment operation at a time, only when a playlist window begins within `aheadSeconds` of the playhead, and requests removal of old/far-ahead buffered data through `AegivueTimelineStream.trim()`. Playlist windows must be ordered and non-overlapping.

`seek(targetSeconds)` increments the scheduler generation, aborts in-flight coordinator fetches via `coordinator.reset()`, clears stale SourceBuffer ranges, and restarts prefetching from the new position. `resolvePlaybackPosition(playhead)` explicitly reports wall-clock gaps without compressing time.

Wired into `<aegivue-timeline-stream-player>` (`apps/web/web/timeline_stream_element.js`) and Flutter's `TimelineStreamPlayer` with automatic fallback to single-file playback. Real-camera clip validation remains manual/opt-in via `apps/web/test_js/mse_real_recordings.mjs`.
