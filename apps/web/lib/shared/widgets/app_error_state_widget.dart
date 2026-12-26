import 'package:aegivue/core/api/api_exception.dart';
import 'package:flutter/material.dart';

class AppErrorStateWidget extends StatelessWidget {
  const AppErrorStateWidget({
    super.key,
    required this.onRetry,
    this.message = 'Unable to load Aegivue data',
    this.error,
  });

  final Future<void> Function() onRetry;
  final String message;
  final Object? error;

  String? _errorDetail() {
    final current = error;
    if (current == null) return null;
    if (current is ApiException) {
      final apiMessage = current.message?.trim();
      if (apiMessage != null && apiMessage.isNotEmpty) return apiMessage;
      if (current.statusCode != null) return 'HTTP ${current.statusCode}';
      return current.toString();
    }
    final text = current.toString().trim();
    return text.isEmpty ? null : text;
  }

  @override
  Widget build(BuildContext context) {
    final detail = _errorDetail();
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_outlined,
              size: 40,
              color: Colors.white38,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (detail != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  detail,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
