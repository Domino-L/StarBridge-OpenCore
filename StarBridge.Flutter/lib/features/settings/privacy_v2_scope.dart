import 'package:flutter/widgets.dart';

import 'privacy_change_queue.dart';

class PrivacyV2Scope extends InheritedWidget {
  const PrivacyV2Scope({required this.queue, required super.child, super.key});
  final PrivacyChangeQueue queue;
  static PrivacyChangeQueue? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PrivacyV2Scope>()?.queue;
  @override
  bool updateShouldNotify(PrivacyV2Scope oldWidget) => queue != oldWidget.queue;
}
