import 'package:aegivue/features/recordings/domain/recording.dart';
import 'package:aegivue/features/recordings/presentation/widgets/recording_card.dart';
import 'package:flutter/material.dart';

class RecordingListWidget extends StatelessWidget {
  const RecordingListWidget({
    super.key,
    required this.recordings,
    required this.onOpen,
    this.selectedId,
    this.cameraNames = const {},
  });

  final List<Recording> recordings;
  final ValueChanged<Recording> onOpen;
  final String? selectedId;
  final Map<String, String> cameraNames;

  @override
  Widget build(BuildContext context) {
    if (recordings.isEmpty) {
      return const _EmptyRecordingList();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = _columnCount(constraints.maxWidth);
        final cardWidth = _cardWidth(constraints.maxWidth, columns);

        return Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final recording in recordings)
              SizedBox(
                width: cardWidth,
                child: RecordingCard(
                  key: ValueKey(recording.id),
                  recording: recording,
                  cameraName: cameraNames[recording.cameraId],
                  selected: recording.id == selectedId,
                  onTap: () => onOpen(recording),
                ),
              ),
          ],
        );
      },
    );
  }
}

class RecordingSliverGrid extends StatelessWidget {
  const RecordingSliverGrid({
    super.key,
    required this.recordings,
    required this.onOpen,
    this.selectedId,
    this.cameraNames = const {},
    this.emptyMessage = 'No finalized recordings yet.',
  });

  final List<Recording> recordings;
  final ValueChanged<Recording> onOpen;
  final String? selectedId;
  final Map<String, String> cameraNames;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (recordings.isEmpty) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        sliver: SliverToBoxAdapter(
          child: _EmptyRecordingList(message: emptyMessage),
        ),
      );
    }

    final footerHeight = MediaQuery.textScalerOf(context).scale(160);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = _columnCount(width);
          final cardWidth = _cardWidth(width, columns);

          return SliverGrid.builder(
            itemCount: recordings.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              mainAxisExtent: (cardWidth * 9 / 16) + footerHeight,
            ),
            itemBuilder: (context, index) {
              final recording = recordings[index];
              return RecordingCard(
                key: ValueKey(recording.id),
                recording: recording,
                cameraName: cameraNames[recording.cameraId],
                selected: recording.id == selectedId,
                onTap: () => onOpen(recording),
              );
            },
          );
        },
      ),
    );
  }
}

class _EmptyRecordingList extends StatelessWidget {
  const _EmptyRecordingList({this.message = 'No finalized recordings yet.'});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Row(
          children: [
            const Icon(Icons.video_library_outlined, color: Colors.white38),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Colors.white54),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

int _columnCount(double width) => width >= 1180
    ? 4
    : width >= 850
    ? 3
    : width >= 540
    ? 2
    : 1;

double _cardWidth(double width, int columns) =>
    (width - ((columns - 1) * 14)) / columns;
