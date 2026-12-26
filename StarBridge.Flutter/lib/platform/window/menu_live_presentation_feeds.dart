import 'menu_attention.dart';
import 'menu_notice.dart';
import 'menu_avatar_presentation.dart';
import 'menu_social_preferences.dart';

import 'dart:convert';

/// Owns display subscriptions for exactly one visible menu opening.
final class MenuLivePresentationFeeds {
  MenuAttentionSource? _attention;
  MenuNoticeSource? _notices;
  int _epoch = 0;
  Map? _settings;
  final _avatarTargets = <MenuAvatarPresentation>{};
  bool get _showAvatars =>
      MenuSocialPreferences.fromSettings(_settings ?? const {})?.showAvatars ??
      false;
  void bindAvatars(Object? target, Map? initialSettings) {
    if (target is! MenuAvatarPresentation) return;
    _settings ??= initialSettings;
    _avatarTargets.add(target);
    target.showAvatars = _showAvatars;
  }

  bool get active => _attention != null || _notices != null;
  bool get hasNotices => _notices != null;
  void holdNotice(int sequence) => _notices?.hold(sequence);
  void updateSettings(Map settings) {
    // Geometry-only preference updates arrive while a window is dragged; only
    // an actual settings change may dismiss the visible notice.
    final changed = jsonEncode(settings) != jsonEncode(_settings);
    _settings = settings;
    if (changed) _notices?.clear();
    for (final target in _avatarTargets) {
      target.showAvatars = _showAvatars;
    }
  }

  String? _context;

  /// The status row is polled; an unchanged row would only rebuild and
  /// repaint the whole full-screen menu surface. Resets with each opening.
  String? changedContext(List<String> values) {
    final payload = contextPayload(values);
    if (payload == null || payload == _context) return null;
    return _context = payload;
  }

  // Five display values, optional presence, then the optional GameLogLocator channel.
  static final _channel = RegExp(r'^[A-Z0-9_-]{2,32}$');

  static List<String>? contextRow(List<dynamic> values) {
    if (values.length < 5 || values.length > 7) return null;
    final base = values.take(6);
    if (!base.every((v) => v is String && v.length <= 512)) return null;
    final row = List<String>.from(base);
    if (values.length == 7) {
      final channel = values[6];
      if (channel is String && _channel.hasMatch(channel)) row.add(channel);
    }
    return row;
  }

  static String? contextPayload(List<String> values) {
    final row = contextRow(values);
    return row == null ? null : jsonEncode(row);
  }

  void start({
    MenuAttentionSource Function()? attention,
    MenuNoticeSource Function()? notices,
    String? Function()? visibleConversationKey,
    Map? settings,
    required bool Function() isCurrent,
    required void Function(Map<String, Object?>, String) publish,
  }) {
    final targets = _avatarTargets.toList();
    stop();
    _avatarTargets.addAll(targets);
    updateSettings(settings ?? const {});
    final epoch = _epoch;
    bool current() => epoch == _epoch && isCurrent();
    try {
      final counts = _attention = attention?.call();
      if (counts != null) {
        void update() {
          if (current()) publish(counts.value.toMap(), 'attentionView');
        }

        counts.addListener(update);
        update();
      }
      final messages = _notices = notices?.call();
      if (messages != null) {
        if (messages is MenuNoticeReadingContext) {
          (messages as MenuNoticeReadingContext).visibleConversationKey =
              visibleConversationKey;
          (messages as MenuNoticeReadingContext).menuSettings = settings == null
              ? null
              : () => _settings;
        }
        void update() {
          if (current()) {
            publish(
              messages.value?.toMap() ??
                  const {'title': '', 'message': '', 'sequence': 0},
              'noticeView',
            );
          }
        }

        messages.addListener(update);
        update();
      }
    } on Object {
      stop();
    }
  }

  void stop() {
    _epoch++;
    _settings = null;
    _context = null;
    _avatarTargets.clear();
    _attention?.dispose();
    _notices?.dispose();
    _attention = null;
    _notices = null;
  }
}
