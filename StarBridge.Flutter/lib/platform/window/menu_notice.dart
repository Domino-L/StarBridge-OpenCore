import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Redacted text and a delivery counter. No account or conversation identifiers.
final class MenuNotice {
  const MenuNotice(this.title, this.message, {this.sequence = 0});
  final String title, message;
  // Scoped to the current source/opening; zero is used for empty presentation.
  final int sequence;
  Map<String, Object> toMap() => {
    'title': title,
    'message': message,
    'sequence': sequence,
  };
  static MenuNotice? parse(Object? payload) {
    if (payload is! String || payload.length > 65536) return null;
    try {
      final raw = jsonDecode(payload);
      if (raw is! Map ||
          raw.length != 3 ||
          raw['sequence'] is! int ||
          (raw['sequence'] as int) < 0 ||
          raw['title'] is! String ||
          raw['message'] is! String ||
          (raw['title'] as String).length > 1024 ||
          (raw['message'] as String).length > 8192) {
        return null;
      }
      return MenuNotice(
        raw['title'] as String,
        raw['message'] as String,
        sequence: raw['sequence'] as int,
      );
    } on Object {
      return null;
    }
  }
}

abstract interface class MenuNoticeSource
    implements ValueListenable<MenuNotice?> {
  void clear();
  void hold(int sequence);
  void dispose();
}

abstract interface class MenuNoticeDeliveryOwner {
  bool get menuNoticeDeliveryActive;
}

/// Primary-engine identity only; never serialized to the menu surface.
abstract interface class MenuConversationVisibility {
  String? get visibleConversationKey;
}

abstract interface class MenuNoticeReadingContext {
  set visibleConversationKey(String? Function()? read);
  set menuSettings(Map? Function()? read);
}
