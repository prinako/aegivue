import 'package:aegivue/core/utils/formatters.dart';
import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_expiry_sheet.dart';
import 'package:aegivue/features/recordings/presentation/widgets/selected_recording_card.dart';
import 'package:flutter/material.dart';

class RecordingDetailsDialog extends StatefulWidget {
  const RecordingDetailsDialog({
    super.key,
    required this.recording,
    this.cameraName,
    this.onSetExpiry,
  });

  final Recording recording;
  final String? cameraName;
  final Future<Recording?> Function()? onSetExpiry;

  @override
  State<RecordingDetailsDialog> createState() => _RecordingDetailsDialogState();
}

class _RecordingDetailsDialogState extends State<RecordingDetailsDialog> {
  late Recording _recording;
  bool _updatingExpiry = false;

  @override
  void initState() {
    super.initState();
    _recording = widget.recording;
  }

  @override
  void didUpdateWidget(covariant RecordingDetailsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recording != widget.recording) {
      _recording = widget.recording;
    }
  }

  Future<void> _setExpiry() async {
    final onSetExpiry = widget.onSetExpiry;
    if (_updatingExpiry || onSetExpiry == null) return;
    setState(() => _updatingExpiry = true);
    try {
      final updated = await onSetExpiry();
      if (!mounted) return;
      setState(() {
        if (updated != null) _recording = updated;
        _updatingExpiry = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _updatingExpiry = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: SingleChildScrollView(
          child: SelectedRecordingCard(
            recording: _recording,
            cameraName: widget.cameraName,
            onSetExpiry: widget.onSetExpiry == null ? null : _setExpiry,
            onClose: () => Navigator.of(context).pop(),
            updatingExpiry: _updatingExpiry,
          ),
        ),
      ),
    );
  }
}

Future<Recording?> promptAndUpdateRecordingExpiry({
  required BuildContext context,
  required Recording recording,
  required Future<Recording?> Function(Recording recording, DateTime? expiresAt)
  onSetExpiry,
}) async {
  final action = await showModalBottomSheet<_ExpiryAction>(
    context: context,
    builder: (sheetContext) => RecordingExpirySheet(
      recording: recording,
      onPick: () => Navigator.of(sheetContext).pop(_ExpiryAction.pick),
      onClear: () => Navigator.of(sheetContext).pop(_ExpiryAction.clear),
    ),
  );
  if (!context.mounted || action == null) return null;

  final DateTime? expiresAt;
  if (action == _ExpiryAction.clear) {
    expiresAt = null;
  } else {
    final date = await _pickExpiryDate(context, recording);
    if (!context.mounted || date == null) return null;
    expiresAt = DateTime(date.year, date.month, date.day, 23, 59, 59);
  }

  try {
    final updated = await onSetExpiry(recording, expiresAt);
    if (!context.mounted) return null;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(_expirySuccessMessage(expiresAt))));
    return updated ?? _recordingWithExpiry(recording, expiresAt);
  } catch (error) {
    if (!context.mounted) return null;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text('Unable to update expiry: $error')));
    return null;
  }
}

enum _ExpiryAction { pick, clear }

Future<DateTime?> _pickExpiryDate(BuildContext context, Recording recording) {
  final now = DateTime.now();
  final firstDate = _startOfDay(now).add(const Duration(days: 1));
  final lastDate = DateTime(now.year + 10, 12, 31);
  final currentDate = _localDate(recording.expiresAt);
  final initialDate = _initialExpiryDate(
    currentDate: currentDate,
    firstDate: firstDate,
    lastDate: lastDate,
    fallback: _startOfDay(now).add(const Duration(days: 7)),
  );
  return showDatePicker(
    context: context,
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
    helpText: 'Delete recording after',
  );
}

Recording _recordingWithExpiry(Recording recording, DateTime? expiresAt) =>
    Recording(
      id: recording.id,
      cameraId: recording.cameraId,
      startTime: recording.startTime,
      endTime: recording.endTime,
      container: recording.container,
      playbackUrl: recording.playbackUrl,
      fileSize: recording.fileSize,
      durationMs: recording.durationMs,
      videoCodec: recording.videoCodec,
      audioCodec: recording.audioCodec,
      width: recording.width,
      height: recording.height,
      fps: recording.fps,
      protected: recording.protected,
      expiresAt: expiresAt,
    );

DateTime _startOfDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

DateTime? _localDate(DateTime? value) {
  if (value == null) return null;
  return _startOfDay(value.toLocal());
}

DateTime _initialExpiryDate({
  required DateTime? currentDate,
  required DateTime firstDate,
  required DateTime lastDate,
  required DateTime fallback,
}) {
  if (currentDate == null || currentDate.isBefore(firstDate)) return fallback;
  if (currentDate.isAfter(lastDate)) return fallback;
  return currentDate;
}

String _expirySuccessMessage(DateTime? expiresAt) => expiresAt == null
    ? 'Recording will now be kept indefinitely.'
    : 'Recording will expire after ${Formatters.expiryDate(expiresAt)}.';
