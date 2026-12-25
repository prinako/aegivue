class AegivueTimelineStreamElement extends HTMLElement {
  constructor() {
    super();
    this.video = null;
    this.state = null;
    this.coordinator = null;
    this.lookahead = null;
    this.mediaAbort = null;
    this.activeProfile = null;
    this.originUtcMs = null;
    this.intervals = [];
    this.profiles = new Map();
    this.lastTimeUpdate = 0;
    this.fallbackEmitted = false;
    this.configureVersion = 0;
    this.attachShadow({ mode: 'open' });
  }

  connectedCallback() {
    this.render();
  }

  disconnectedCallback() {
    this.teardownSession();
    this.releaseVideo();
    this.video = null;
    this.state = null;
  }

  render() {
    this.releaseVideo();
    this.shadowRoot.innerHTML = `
      <style>
        :host { display:block; width:100%; height:100%; background:#07090d; }
        .root { position:relative; width:100%; height:100%; overflow:hidden; background:#07090d; }
        video { width:100%; height:100%; object-fit:contain; display:block; background:#07090d; }
        .state { position:absolute; inset:0; display:flex; align-items:center; justify-content:center;
                 color:rgba(255,255,255,.55); font:500 12px system-ui,sans-serif; pointer-events:none; }
      </style>
      <div class="root">
        <video controls playsinline preload="metadata"></video>
        <div class="state">Loading timeline stream…</div>
      </div>`;
    this.video = this.shadowRoot.querySelector('video');
    this.state = this.shadowRoot.querySelector('.state');
    this._bindVideoEvents();
  }

  _bindVideoEvents() {
    if (!this.video) return;
    this.mediaAbort?.abort();
    this.mediaAbort = new AbortController();
    const signal = this.mediaAbort.signal;
    const video = this.video;

    const emit = (phase, error = null) => this._emitPlayback(phase, error);
    video.addEventListener('loadstart', () => emit('loading'), { signal });
    video.addEventListener('waiting', () => emit('loading'), { signal });
    video.addEventListener('loadedmetadata', () => emit('ready'), { signal });
    video.addEventListener('loadeddata', () => this._hideState(), { signal });
    video.addEventListener('play', () => {
      this._hideState();
      emit('playing');
    }, { signal });
    video.addEventListener('pause', () => {
      if (!video.ended) emit('paused');
    }, { signal });
    video.addEventListener('seeked', () => emit('seeked'), { signal });
    video.addEventListener('ended', () => emit('ended'), { signal });
    video.addEventListener('timeupdate', () => {
      const now = Date.now();
      if (now - this.lastTimeUpdate < 200 && !video.ended) return;
      this.lastTimeUpdate = now;
      this.lookahead?.tick(video.currentTime);
      emit(video.paused ? 'paused' : 'playing');
    }, { signal });
    video.addEventListener('error', () => {
      this._emitFallback('media-error');
    }, { signal });
  }

  _hasMseSupport() {
    return (
      typeof MediaSource !== 'undefined' &&
      Boolean(window.AegivueTimelineFragmentCoordinator) &&
      Boolean(window.AegivueTimelineLookahead)
    );
  }

  _normalizeIntervals(rawIntervals, originUtcMs) {
    return rawIntervals
      .map((item) => {
        const startMs = Date.parse(item.startTime);
        const endMs = Date.parse(item.endTime);
        return {
          ...item,
          startSec: Math.max(0, (startMs - originUtcMs) / 1000),
          endSec: Math.max(0, (endMs - originUtcMs) / 1000),
        };
      })
      .filter((item) => item.endSec > item.startSec)
      .sort((a, b) => a.startSec - b.startSec);
  }

  _parseTimelineConfig(configOrJson) {
    const config = typeof configOrJson === 'string' ? JSON.parse(configOrJson) : configOrJson;
    if (!config || !Number.isFinite(config.originUtcMs) || !Array.isArray(config.intervals) || !config.intervals.length) {
      this._emitFallback('invalid-timeline-config');
      return null;
    }
    if (!this._hasMseSupport()) {
      this._emitFallback('mse-unsupported');
      return null;
    }
    const intervals = this._normalizeIntervals(config.intervals, config.originUtcMs);
    if (!intervals.length) {
      this._emitFallback('empty-timeline');
      return null;
    }
    const initialSeconds = Number.isFinite(config.initialSeconds) ? Math.max(0, config.initialSeconds) : 0;
    return {
      originUtcMs: config.originUtcMs,
      initialSeconds,
      autoplay: Boolean(config.autoplay),
      intervals,
    };
  }

  _pickStartInterval(intervals, initialSeconds) {
    return (
      intervals.find((i) => initialSeconds >= i.startSec && initialSeconds < i.endSec) ??
      intervals.find((i) => i.startSec >= initialSeconds) ??
      intervals[0]
    );
  }

  async _resolveSupportedProfile(interval) {
    const profile = await this._getProfile(interval.recordingId, interval.profileUrl);
    if (!profile) {
      this._emitFallback('profile-unsupported');
      return null;
    }
    if (!MediaSource.isTypeSupported(profile.mimeType)) {
      this._emitFallback('codec-unsupported');
      return null;
    }
    return profile;
  }

  _canReuseSession(originUtcMs, profile) {
    return (
      Boolean(this.coordinator) &&
      Boolean(this.lookahead) &&
      this.originUtcMs === originUtcMs &&
      this.activeProfile?.codecFingerprint === profile.codecFingerprint
    );
  }

  _fetchMeasuredFragment(rec, signal) {
    const params = new URLSearchParams({
      startSeconds: String(rec.startSeconds ?? 0),
      durationSeconds: String(rec.durationSeconds ?? 10),
    });
    return fetch(`${rec.fragmentUrl}?${params.toString()}`, { signal });
  }

  async _enqueueVerified(baseEnqueue, expectedFingerprint, rec) {
    const recProfile = await this._getProfile(rec.recordingId, rec.profileUrl);
    if (!recProfile) {
      this._emitFallback('profile-unsupported');
      throw new Error('Recording profile unavailable');
    }
    if (recProfile.codecFingerprint !== expectedFingerprint) {
      this._emitFallback('codec-discontinuity');
      throw new Error('Incompatible recording codec configuration');
    }
    return baseEnqueue({
      ...rec,
      codecFingerprint: recProfile.codecFingerprint,
      videoTrackId: recProfile.videoTrackId,
    });
  }

  _handleLookaheadError(error) {
    const message = error instanceof Error ? error.message : String(error);
    if (/Incompatible|codec/i.test(message)) {
      this._emitFallback('codec-discontinuity');
      return;
    }
    if (!/cancelled|disposed|reset/i.test(message)) {
      this._emitPlayback('error', message);
    }
  }

  _ensureSession(originUtcMs, profile) {
    if (this._canReuseSession(originUtcMs, profile)) return;
    this.teardownSession();
    const coordinator = new window.AegivueTimelineFragmentCoordinator(this.video, {
      mimeType: profile.mimeType,
      originMs: originUtcMs,
      codecFingerprint: profile.codecFingerprint,
      fetchFragment: (rec, signal) => this._fetchMeasuredFragment(rec, signal),
    });
    const baseEnqueue = coordinator.enqueue.bind(coordinator);
    coordinator.enqueue = (rec) => this._enqueueVerified(baseEnqueue, profile.codecFingerprint, rec);
    this.coordinator = coordinator;
    this.lookahead = new window.AegivueTimelineLookahead(coordinator, {
      aheadSeconds: 20,
      behindSeconds: 20,
      onError: (error) => this._handleLookaheadError(error),
    });
  }

  async configureTimeline(configOrJson) {
    const version = ++this.configureVersion;
    const parsed = this._parseTimelineConfig(configOrJson);
    if (!parsed) return;

    this.fallbackEmitted = false;
    const { originUtcMs, initialSeconds, autoplay, intervals } = parsed;
    const startInterval = this._pickStartInterval(intervals, initialSeconds);
    const profile = await this._resolveSupportedProfile(startInterval);
    if (version !== this.configureVersion || !profile) return;

    this._ensureSession(originUtcMs, profile);
    this.originUtcMs = originUtcMs;
    this.intervals = intervals;
    this.activeProfile = profile;

    this.lookahead.setPlaylist(this._buildPlaylist(intervals));
    this.seekTo(initialSeconds);
    if (autoplay) this.playMedia();
  }

  _roundMillis(seconds) {
    return Math.round(seconds * 1000) / 1000;
  }

  _chunkInterval(interval, cursorEnd, chunkSeconds) {
    const minFragmentSeconds = 0.1;
    const maxFragmentSeconds = 30;
    const mergeTailSeconds = 2;
    const items = [];
    const duration = interval.endSec - interval.startSec;
    let offset = 0;

    while (offset < duration) {
      const remaining = duration - offset;
      const shouldMergeTail =
        remaining > chunkSeconds &&
        remaining - chunkSeconds <= mergeTailSeconds &&
        remaining <= maxFragmentSeconds;
      const step = shouldMergeTail ? remaining : Math.min(chunkSeconds, remaining);
      const start = interval.startSec + offset;
      const end = start + step;
      offset += step;

      if (end <= cursorEnd) continue;
      const clampedStart = Math.max(start, cursorEnd);
      const startSeconds = this._roundMillis(clampedStart - interval.startSec);
      const durationSeconds = this._roundMillis(end - clampedStart);
      if (durationSeconds < minFragmentSeconds) continue;

      items.push({
        start: clampedStart,
        end,
        recording: {
          recordingId: interval.recordingId,
          startTime: interval.startTime,
          endTime: interval.endTime,
          startSeconds,
          durationSeconds: Math.min(maxFragmentSeconds, durationSeconds),
          profileUrl: interval.profileUrl,
          fragmentUrl: interval.fragmentUrl,
        },
      });
      cursorEnd = end;
    }
    return { items, cursorEnd };
  }

  _buildPlaylist(intervals, chunkSeconds = 10) {
    const allItems = [];
    let cursorEnd = 0;
    for (const interval of intervals) {
      const result = this._chunkInterval(interval, cursorEnd, chunkSeconds);
      allItems.push(...result.items);
      cursorEnd = result.cursorEnd;
    }
    return allItems;
  }

  async _getProfile(recordingId, profileUrl) {
    if (this.profiles.has(recordingId)) return this.profiles.get(recordingId);
    try {
      const response = await fetch(profileUrl);
      if (!response?.ok) return null;
      const profile = await response.json();
      if (
        !profile ||
        typeof profile.codecFingerprint !== 'string' ||
        typeof profile.mimeType !== 'string' ||
        typeof profile.videoTrackId !== 'number'
      ) {
        return null;
      }
      this.profiles.set(recordingId, profile);
      return profile;
    } catch (_) {
      return null;
    }
  }

  playMedia() {
    if (!this.video) return;
    const playing = this.video.play();
    if (playing?.catch) {
      playing.catch(() => this._emitPlayback('error', 'Unable to start playback'));
    }
  }

  pauseMedia() {
    this.video?.pause();
  }

  setMuted(muted) {
    if (this.video) this.video.muted = Boolean(muted);
  }

  async toggleFullscreen() {
    if (!this.video) return;
    if (document.fullscreenElement) {
      await document.exitFullscreen?.();
      return;
    }
    await this.video.requestFullscreen?.();
  }

  seekTo(seconds) {
    if (!Number.isFinite(seconds) || seconds < 0) return;
    if (!this.lookahead || !this.coordinator) {
      if (this.video) this.video.currentTime = seconds;
      return;
    }
    const ranges = this.coordinator.stream?.bufferedRanges?.() ?? [];
    const buffered = ranges.some((r) => seconds >= r.start && seconds <= r.end);
    if (buffered) {
      this.coordinator.seekTo(seconds);
      this.lookahead.tick(seconds);
      return;
    }
    Promise.resolve(this.lookahead.seek(seconds)).then(() => {
      this.lookahead?.tick(seconds);
    });
  }

  _resolveActiveInterval(timelineSeconds) {
    if (!Number.isFinite(timelineSeconds)) return null;
    for (const item of this.intervals) {
      if (timelineSeconds >= item.startSec && timelineSeconds <= item.endSec) {
        return item;
      }
    }
    return null;
  }

  _emitPlayback(phase, error = null) {
    if (!this.video) return;
    const timelineSeconds = Number.isFinite(this.video.currentTime) ? this.video.currentTime : 0;
    const active = this._resolveActiveInterval(timelineSeconds);
    const recordingOffset = active ? Math.max(0, timelineSeconds - active.startSec) : timelineSeconds;
    const duration = active ? active.endSec - active.startSec : this.video.duration;

    this.setAttribute('playback-phase', phase);
    this.setAttribute('current-time', String(recordingOffset));
    this.setAttribute('media-duration', Number.isFinite(duration) ? String(duration) : '');
    if (active) this.setAttribute('active-recording-id', active.recordingId);
    else this.removeAttribute('active-recording-id');
    if (error) this.setAttribute('playback-error', error);
    else this.removeAttribute('playback-error');
    this.dispatchEvent(new CustomEvent('aegivue-playback', { bubbles: false }));
  }

  _emitFallback(reason) {
    if (this.fallbackEmitted) return;
    this.fallbackEmitted = true;
    this.teardownSession();
    this.setAttribute('fallback-reason', reason);
    this.dispatchEvent(new CustomEvent('aegivue-timeline-fallback', { bubbles: false }));
  }

  _hideState() {
    if (this.state) this.state.style.display = 'none';
  }

  teardownSession() {
    this.lookahead?.dispose();
    this.lookahead = null;
    this.coordinator?.dispose();
    this.coordinator = null;
  }

  releaseVideo() {
    this.mediaAbort?.abort();
    this.mediaAbort = null;
    if (!this.video) return;
    this.video.pause();
    this.video.removeAttribute('src');
    this.video.load();
  }
}

if (!customElements.get('aegivue-timeline-stream-player')) {
  customElements.define('aegivue-timeline-stream-player', AegivueTimelineStreamElement);
}
