class AegivueLivePlayer extends HTMLElement {
  static get observedAttributes() { return ['camera-id']; }

  constructor() {
    super();
    this.hls = null;
    this.peer = null;
    this.whepSession = null;
    this.whepAbortController = null;
    this.video = null;
    this.generation = 0;
    this.active = false;
    this.isVisible = true;
    this.intersectionObserver = null;
    this.handleVisibilityChange = () => this.syncPlaybackState();
    this.attachShadow({ mode: 'open' });
  }

  connectedCallback() {
    this.render();
    this.attachLifecycleObservers();
    this.syncPlaybackState();
  }

  disconnectedCallback() {
    this.detachLifecycleObservers();
    this.active = false;
    this.stop();
  }

  attributeChangedCallback(name, oldValue, newValue) {
    if (name === 'camera-id' && oldValue !== newValue && this.isConnected) {
      if (this.active) {
        this.active = false;
        this.stop();
      }
      this.syncPlaybackState();
    }
  }

  isDocumentHidden() {
    return typeof document !== 'undefined' && Boolean(document.hidden);
  }

  attachLifecycleObservers() {
    this.detachLifecycleObservers();
    if (
      typeof document !== 'undefined' &&
      typeof document.addEventListener === 'function'
    ) {
      document.addEventListener('visibilitychange', this.handleVisibilityChange);
    }
    if (typeof IntersectionObserver === 'function') {
      this.isVisible = false;
      this.intersectionObserver = new IntersectionObserver(
        (entries) => {
          const entry = entries[entries.length - 1];
          if (!entry) return;
          this.isVisible = Boolean(entry.isIntersecting);
          this.syncPlaybackState();
        },
        { threshold: 0.01 },
      );
      this.intersectionObserver.observe(this);
    } else {
      this.isVisible = true;
    }
  }

  detachLifecycleObservers() {
    if (
      typeof document !== 'undefined' &&
      typeof document.removeEventListener === 'function'
    ) {
      document.removeEventListener(
        'visibilitychange',
        this.handleVisibilityChange,
      );
    }
    if (this.intersectionObserver) {
      this.intersectionObserver.disconnect();
      this.intersectionObserver = null;
    }
  }

  syncPlaybackState() {
    const shouldPlay =
      Boolean(this.isConnected) && !this.isDocumentHidden() && this.isVisible;
    if (shouldPlay === this.active) return;
    this.active = shouldPlay;
    if (shouldPlay) {
      this.start();
    } else {
      this.stop();
    }
  }

  render() {
    this.shadowRoot.innerHTML = `
      <style>
        :host { display:block; width:100%; height:100%; background:#07090d; }
        video { width:100%; height:100%; object-fit:cover; display:block; background:#07090d; }
        .state { position:absolute; inset:0; display:flex; align-items:center; justify-content:center;
                 color:rgba(255,255,255,.55); font:500 12px system-ui,sans-serif; }
        .root { position:relative; width:100%; height:100%; overflow:hidden; }
      </style>
      <div class="root">
        <video autoplay muted playsinline></video>
        <div class="state">Connecting live view…</div>
      </div>`;
    this.video = this.shadowRoot.querySelector('video');
    this.state = this.shadowRoot.querySelector('.state');
  }

  async start() {
    const cameraId = this.getAttribute('camera-id');
    if (!cameraId || !this.video) return;

    const generation = ++this.generation;
    this.setState('Connecting WebRTC…');

    try {
      await this.startWebRtc(cameraId, generation);
    } catch (error) {
      if (generation !== this.generation) return;
      console.warn(`WebRTC live view failed for ${cameraId}; falling back to HLS`, error);
      this.cleanupPeer();
      this.setState('WebRTC unavailable — using HLS…');
      this.startHls(cameraId, generation);
    }
  }

  async startWebRtc(cameraId, generation) {
    if (!window.RTCPeerConnection) throw new Error('WebRTC is not supported by this browser');

    const peer = new RTCPeerConnection();
    this.peer = peer;

    peer.addTransceiver('video', { direction: 'recvonly' });
    peer.ontrack = (event) => {
      if (generation !== this.generation || !this.video) return;
      this.video.srcObject = event.streams[0] || new MediaStream([event.track]);
      this.video.play().catch(() => {});
    };
    peer.onconnectionstatechange = () => {
      if (generation !== this.generation) return;
      if (peer.connectionState === 'connected') this.hideState();
      if (peer.connectionState === 'failed') this.failWebRtcToHls(cameraId, generation);
    };

    const offer = await peer.createOffer();
    await peer.setLocalDescription(offer);
    await this.waitForIceGathering(peer);
    if (generation !== this.generation) return;

    const endpoint = `/webrtc/${encodeURIComponent(cameraId)}/whep`;
    const result = await this.fetchResponseTextWithTimeout(endpoint, {
      method: 'POST',
      headers: { 'Content-Type': 'application/sdp' },
      body: peer.localDescription.sdp,
      cache: 'no-store',
    });
    const response = result.response;

    if (!response.ok) {
      throw new Error(`WHEP returned HTTP ${response.status}`);
    }

    const session = this.resolveWhepSessionPath(response.headers.get('Location'));

    const answer = result.text;
    if (generation !== this.generation) {
      if (session) this.deleteWhepSession(session);
      return;
    }
    this.whepSession = session;
    await peer.setRemoteDescription({ type: 'answer', sdp: answer });
  }

  async fetchResponseTextWithTimeout(url, options, timeoutMs = 10000) {
    const controller = new AbortController();
    this.whepAbortController = controller;
    const timeout = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const response = await fetch(url, { ...options, signal: controller.signal });
      const text = await response.text();
      return { response, text };
    } finally {
      clearTimeout(timeout);
      if (this.whepAbortController === controller) this.whepAbortController = null;
    }
  }

  waitForIceGathering(peer) {
    if (peer.iceGatheringState === 'complete') return Promise.resolve();
    return new Promise((resolve, reject) => {
      const timeout = setTimeout(() => {
        peer.removeEventListener('icegatheringstatechange', onChange);
        reject(new Error('WebRTC ICE gathering timed out'));
      }, 5000);
      const onChange = () => {
        if (peer.iceGatheringState === 'complete') {
          clearTimeout(timeout);
          peer.removeEventListener('icegatheringstatechange', onChange);
          resolve();
        }
      };
      peer.addEventListener('icegatheringstatechange', onChange);
    });
  }

  failWebRtcToHls(cameraId, generation) {
    if (generation !== this.generation || this.hls) return;
    console.warn(`WebRTC peer connection failed for ${cameraId}; falling back to HLS`);
    this.cleanupPeer();
    this.setState('WebRTC unavailable — using HLS…');
    this.startHls(cameraId, generation);
  }

  startHls(cameraId, generation) {
    if (generation !== this.generation || !this.video) return;
    const source = `/live/${encodeURIComponent(cameraId)}/index.m3u8`;
    const ready = () => {
      if (generation === this.generation) this.hideState();
    };
    const failed = () => {
      if (generation === this.generation) this.setState('Live stream unavailable');
    };

    this.video.addEventListener('playing', ready, { once: true });
    this.video.addEventListener('error', failed, { once: true });

    if (this.video.canPlayType('application/vnd.apple.mpegurl')) {
      this.video.src = source;
      this.video.play().catch(() => {});
      return;
    }

    if (window.Hls && Hls.isSupported()) {
      this.hls = new Hls({
        lowLatencyMode: true,
        liveSyncDurationCount: 1,
        liveMaxLatencyDurationCount: 3,
        maxLiveSyncPlaybackRate: 1.5,
      });
      this.hls.loadSource(source);
      this.hls.attachMedia(this.video);
      this.hls.on(Hls.Events.MANIFEST_PARSED, () => {
        this.video.play().catch(() => {});
      });
      this.hls.on(Hls.Events.ERROR, (_event, data) => {
        if (data.fatal) failed();
      });
      return;
    }

    failed();
  }

  setState(message) {
    if (!this.state) return;
    this.state.style.display = 'flex';
    this.state.textContent = message;
  }

  hideState() {
    if (this.state) this.state.style.display = 'none';
  }

  resolveWhepSessionPath(location) {
    if (!location) return null;
    const parsed = new URL(location, window.location.origin);
    if (parsed.pathname.startsWith('/webrtc/')) return parsed.pathname;
    return `/webrtc${parsed.pathname}`;
  }

  cleanupPeer(closeDelayMs = 500) {
    const peer = this.peer;
    const session = this.whepSession;
    this.peer = null;
    this.whepSession = null;

    if (peer) {
      peer.ontrack = null;
      peer.onconnectionstatechange = null;
    }

    if (!session || peer?.connectionState === 'closed') {
      peer?.close();
      return;
    }

    const deleting = this.deleteWhepSession(session);
    if (!peer) return;

    let closed = false;
    const closeOnce = () => {
      if (closed) return;
      closed = true;
      clearTimeout(timer);
      peer.close();
    };
    const timer = setTimeout(closeOnce, closeDelayMs);
    deleting.finally(closeOnce);
  }

  deleteWhepSession(session) {
    return fetch(session, { method: 'DELETE', keepalive: true }).catch(
      () => {},
    );
  }

  stop() {
    this.generation++;
    if (this.whepAbortController) {
      this.whepAbortController.abort();
      this.whepAbortController = null;
    }
    this.cleanupPeer();
    if (this.hls) {
      this.hls.destroy();
      this.hls = null;
    }
    if (this.video) {
      this.video.pause();
      this.video.srcObject = null;
      this.video.removeAttribute('src');
      this.video.load();
    }
  }
}

if (!customElements.get('aegivue-live-player')) {
  customElements.define('aegivue-live-player', AegivueLivePlayer);
}
