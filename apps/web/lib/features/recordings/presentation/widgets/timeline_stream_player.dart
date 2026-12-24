import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:aegivue/features/recordings/presentation/models/recording_playback.dart';
import 'package:aegivue/features/recordings/presentation/models/timeline_stream_config.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_player.dart';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

class TimelineStreamPlayer extends StatefulWidget {
  const TimelineStreamPlayer({
    super.key,
    required this.cameraId,
    required this.config,
    required this.fallbackRecordingId,
    this.controller,
    this.muted = false,
    this.onPlaybackEvent,
    this.onFallback,
  });

  final String cameraId;
  final TimelineStreamConfig config;
  final String fallbackRecordingId;
  final RecordingPlayerController? controller;
  final bool muted;
  final void Function(String recordingId, RecordingPlaybackEvent event)?
  onPlaybackEvent;
  final ValueChanged<String>? onFallback;

  static bool isSupportedInBrowser() {
    if (!globalContext.hasProperty('MediaSource'.toJS).toDart) return false;
    final defined = web.window.customElements.get(
      'aegivue-timeline-stream-player',
    );
    return defined != null && !defined.isUndefinedOrNull;
  }

  @override
  State<TimelineStreamPlayer> createState() => _TimelineStreamPlayerState();
}

class _TimelineStreamPlayerState extends State<TimelineStreamPlayer> {
  final Object _owner = Object();
  web.HTMLElement? _element;
  JSFunction? _playbackListener;
  JSFunction? _fallbackListener;

  @override
  void didUpdateWidget(covariant TimelineStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?.detachPlayer(_owner);
      _bindController();
    }
    if (oldWidget.config.playlistSignature != widget.config.playlistSignature) {
      _configureElement();
    }
    if (oldWidget.muted != widget.muted) {
      _applyMuted();
    }
  }

  @override
  void dispose() {
    final element = _element;
    if (element != null) {
      if (_playbackListener != null) {
        element.removeEventListener('aegivue-playback', _playbackListener);
      }
      if (_fallbackListener != null) {
        element.removeEventListener(
          'aegivue-timeline-fallback',
          _fallbackListener,
        );
      }
    }
    widget.controller?.detachPlayer(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      key: ValueKey('timeline-stream-${widget.cameraId}'),
      tagName: 'aegivue-timeline-stream-player',
      onElementCreated: (element) {
        element as web.HTMLElement;
        _element = element;
        element.style.width = '100%';
        element.style.height = '100%';
        element.style.display = 'block';
        element.style.pointerEvents = 'auto';

        final playbackListener = ((web.Event _) => _handlePlaybackEvent()).toJS;
        _playbackListener = playbackListener;
        element.addEventListener('aegivue-playback', playbackListener);

        final fallbackListener = ((web.Event _) => _handleFallback()).toJS;
        _fallbackListener = fallbackListener;
        element.addEventListener('aegivue-timeline-fallback', fallbackListener);

        _bindController();
        _applyMuted();
        _configureElement();
      },
    );
  }

  void _configureElement() {
    final element = _element;
    if (element == null) return;
    final jsObj = element as JSObject;
    if (!jsObj.hasProperty('configureTimeline'.toJS).toDart) return;
    _AegivueTimelineStreamElement._(
      jsObj,
    ).configureTimeline(widget.config.toJsonString());
  }

  void _applyMuted() {
    final element = _element;
    if (element == null) return;
    final jsObj = element as JSObject;
    if (!jsObj.hasProperty('setMuted'.toJS).toDart) return;
    _AegivueTimelineStreamElement._(jsObj).setMuted(widget.muted);
  }

  void _bindController() {
    final element = _element;
    final controller = widget.controller;
    if (element == null || controller == null) return;
    final jsObj = element as JSObject;
    final player = _AegivueTimelineStreamElement._(jsObj);
    controller.attachPlayer(
      owner: _owner,
      play: () {
        if (jsObj.hasProperty('playMedia'.toJS).toDart) player.playMedia();
      },
      pause: () {
        if (jsObj.hasProperty('pauseMedia'.toJS).toDart) player.pauseMedia();
      },
      seek: (seconds) {
        if (jsObj.hasProperty('seekTo'.toJS).toDart) player.seekTo(seconds);
      },
      setMuted: (muted) {
        if (jsObj.hasProperty('setMuted'.toJS).toDart) player.setMuted(muted);
      },
      toggleFullscreen: () {
        if (jsObj.hasProperty('toggleFullscreen'.toJS).toDart) {
          player.toggleFullscreen();
        }
      },
    );
  }

  void _handlePlaybackEvent() {
    final element = _element;
    final callback = widget.onPlaybackEvent;
    if (element == null || callback == null) return;
    final phase = switch (element.getAttribute('playback-phase')) {
      'loading' => RecordingPlaybackPhase.loading,
      'ready' || 'seeked' => RecordingPlaybackPhase.ready,
      'playing' => RecordingPlaybackPhase.playing,
      'paused' => RecordingPlaybackPhase.paused,
      'ended' => RecordingPlaybackPhase.ended,
      'error' => RecordingPlaybackPhase.error,
      _ => RecordingPlaybackPhase.idle,
    };
    final recordingId =
        element.getAttribute('active-recording-id') ??
        widget.fallbackRecordingId;
    callback(
      recordingId,
      RecordingPlaybackEvent(
        phase: phase,
        position: _seconds(element.getAttribute('current-time')),
        duration: _optionalSeconds(element.getAttribute('media-duration')),
        error: element.getAttribute('playback-error'),
      ),
    );
  }

  void _handleFallback() {
    final reason = _element?.getAttribute('fallback-reason') ?? 'mse-fallback';
    widget.onFallback?.call(reason);
  }
}

Duration _seconds(String? value) => _optionalSeconds(value) ?? Duration.zero;

Duration? _optionalSeconds(String? value) {
  final seconds = double.tryParse(value ?? '');
  if (seconds == null || !seconds.isFinite || seconds < 0) return null;
  return Duration(
    microseconds: (seconds * Duration.microsecondsPerSecond).round(),
  );
}

@JS()
extension type _AegivueTimelineStreamElement._(JSObject _) implements JSObject {
  external void configureTimeline(String configJson);
  external void playMedia();
  external void pauseMedia();
  external void seekTo(double seconds);
  external void setMuted(bool muted);
  external void toggleFullscreen();
}
