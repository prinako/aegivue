import 'package:flutter/widgets.dart';

class LiveStreamScope extends InheritedWidget {
  const LiveStreamScope({
    super.key,
    required this.active,
    required super.child,
  });

  final bool active;

  static bool isActiveOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LiveStreamScope>();
    return (scope?.active ?? true) && TickerMode.of(context);
  }

  @override
  bool updateShouldNotify(LiveStreamScope oldWidget) =>
      active != oldWidget.active;
}
