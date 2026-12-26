abstract final class CameraFormValidators {
  static String? requiredText(String? value) =>
      value == null || value.trim().isEmpty ? 'Required' : null;

  static String? stream(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return 'Required';
    return trimmed.startsWith('/') ? null : 'Stream path must start with /';
  }

  static String? optionalStream(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return stream(trimmed);
  }

  static String? integer(String? value, {required int min, required int max}) {
    final parsed = int.tryParse(value?.trim() ?? '');
    if (parsed == null) return 'Enter a number';
    if (parsed < min || parsed > max) return 'Use a value from $min to $max';
    return null;
  }

  static String? optionalInteger(
    String? value, {
    required int min,
    required int max,
  }) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return integer(trimmed, min: min, max: max);
  }

  static String? fps(String? value) {
    final parsed = double.tryParse(value?.trim() ?? '');
    if (parsed == null) return 'Enter a number';
    if (parsed < 0.1 || parsed > 30) return 'Use a value from 0.1 to 30';
    return null;
  }

  static String? cameraId(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return 'Required';
    final valid = RegExp(r'^[a-z0-9][a-z0-9_-]{2,63}$').hasMatch(trimmed);
    return valid ? null : 'Use 3–64 lowercase letters, numbers, _ or -';
  }
}
