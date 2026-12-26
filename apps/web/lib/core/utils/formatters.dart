abstract final class Formatters {
  static String cameraState(String state) => state.isEmpty
      ? 'Unknown'
      : '${state[0].toUpperCase()}${state.substring(1)}';

  static String recordingTimestamp(DateTime value) {
    final time = value.toLocal();
    return '${_two(time.day)}/${_two(time.month)}/${time.year}  '
        '${_two(time.hour)}:${_two(time.minute)}';
  }

  static String expiryDate(DateTime value) {
    final time = value.toLocal();
    return '${_two(time.day)}/${_two(time.month)}/${time.year}';
  }

  static String eventTimestamp(DateTime value) {
    final time = value.toLocal();
    return '${time.year.toString().padLeft(4, '0')}-'
        '${_two(time.month)}-${_two(time.day)} '
        '${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';
  }

  static String fileSize(int bytes) {
    final safeBytes = bytes < 0 ? 0 : bytes;
    const kib = 1024;
    const mib = 1024 * 1024;
    const gib = 1024 * 1024 * 1024;
    if (safeBytes < kib) return '$safeBytes B';
    if (safeBytes < mib) return '${(safeBytes / kib).toStringAsFixed(1)} KB';
    if (safeBytes < gib) return '${(safeBytes / mib).toStringAsFixed(1)} MB';
    return '${(safeBytes / gib).toStringAsFixed(2)} GB';
  }

  static String duration(Duration value) {
    final totalSeconds = value.isNegative ? 0 : value.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) return '${hours}h ${minutes}m ${seconds}s';
    if (minutes > 0) return '${minutes}m ${seconds}s';
    return '${seconds}s';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
