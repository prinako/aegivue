import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_details_dialog.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_list_widget.dart';
import 'package:aegivue/shared/widgets/section_title_widget.dart';
import 'package:flutter/material.dart';

class DashboardRecentRecordings extends StatelessWidget {
  const DashboardRecentRecordings({
    super.key,
    required this.recordings,
    this.cameraNames = const {},
    this.onSetExpiry,
    this.updatingExpiry = false,
  });

  final List<Recording> recordings;
  final Map<String, String> cameraNames;
  final Future<Recording?> Function(Recording recording, DateTime? expiresAt)?
  onSetExpiry;
  final bool updatingExpiry;

  Future<void> _openRecording(BuildContext context, Recording recording) {
    final setExpiry = onSetExpiry;
    var current = recording;
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => RecordingDetailsDialog(
        recording: current,
        cameraName: cameraNames[recording.cameraId],
        onSetExpiry: setExpiry == null
            ? null
            : () async {
                if (updatingExpiry) return null;
                final updated = await promptAndUpdateRecordingExpiry(
                  context: dialogContext,
                  recording: current,
                  onSetExpiry: setExpiry,
                );
                if (updated != null) current = updated;
                return updated;
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitleWidget(
          title: 'Recent recordings',
          subtitle: 'Latest finalized camera segments',
        ),
        const SizedBox(height: 12),
        RecordingListWidget(
          recordings: recordings.take(6).toList(),
          cameraNames: cameraNames,
          onOpen: (recording) => _openRecording(context, recording),
        ),
      ],
    );
  }
}
