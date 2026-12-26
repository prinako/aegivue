import 'package:aegivue/core/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cameraState capitalizes states and handles empty values', () {
    expect(Formatters.cameraState(''), 'Unknown');
    expect(Formatters.cameraState('online'), 'Online');
    expect(Formatters.cameraState('Offline'), 'Offline');
  });

  test('recordingTimestamp formats local date and time with padding', () {
    final local = DateTime(2026, 9, 5, 8, 7);
    expect(Formatters.recordingTimestamp(local), '05/09/2026  08:07');

    final utc = DateTime.utc(2026, 9, 5, 8, 7);
    expect(
      Formatters.recordingTimestamp(utc),
      Formatters.recordingTimestamp(utc.toLocal()),
    );
  });

  test('expiryDate formats local dates as DD/MM/YYYY', () {
    final local = DateTime(2026, 4, 3, 23, 59);
    expect(Formatters.expiryDate(local), '03/04/2026');

    final utc = DateTime.utc(2026, 4, 3, 23, 59);
    expect(Formatters.expiryDate(utc), Formatters.expiryDate(utc.toLocal()));
  });

  test('eventTimestamp formats local timestamps as YYYY-MM-DD HH:MM:SS', () {
    final local = DateTime(2026, 9, 5, 8, 7, 3);
    expect(Formatters.eventTimestamp(local), '2026-09-05 08:07:03');

    final utc = DateTime.utc(2026, 9, 5, 8, 7, 3);
    expect(
      Formatters.eventTimestamp(utc),
      Formatters.eventTimestamp(utc.toLocal()),
    );
  });

  test('fileSize formats bytes, KB, MB, and GB cleanly', () {
    expect(Formatters.fileSize(-10), '0 B');
    expect(Formatters.fileSize(0), '0 B');
    expect(Formatters.fileSize(512), '512 B');
    expect(Formatters.fileSize(1024), '1.0 KB');
    expect(Formatters.fileSize(1536), '1.5 KB');
    expect(Formatters.fileSize(1024 * 1024), '1.0 MB');
    expect(Formatters.fileSize(2621440), '2.5 MB');
    expect(Formatters.fileSize(1024 * 1024 * 1024), '1.00 GB');
    expect(Formatters.fileSize(1610612736), '1.50 GB');
  });

  test('duration formats seconds, minutes, and hours', () {
    expect(Formatters.duration(const Duration(seconds: -5)), '0s');
    expect(Formatters.duration(Duration.zero), '0s');
    expect(Formatters.duration(const Duration(seconds: 42)), '42s');
    expect(Formatters.duration(const Duration(seconds: 60)), '1m 0s');
    expect(
      Formatters.duration(const Duration(minutes: 4, seconds: 9)),
      '4m 9s',
    );
    expect(Formatters.duration(const Duration(hours: 1)), '1h 0m 0s');
    expect(
      Formatters.duration(const Duration(hours: 2, minutes: 15, seconds: 30)),
      '2h 15m 30s',
    );
  });
}
