// D413: SCM Core group and room messages are their own notification source,
// shown only when the Host reports it (an older Host has no such row).
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_sources.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';

Map<String, Object?> _body([Map<String, Object?> extra = const {}]) => {
  'schemaVersion': 1,
  'revision': 4,
  'sources': const [],
  'roomMode': 'normal',
  'friendMode': 'normal',
  'directMessageMode': 'normal',
  'groupMode': 'normal',
  ...extra,
};

void main() {
  test('group and room messages are their own source, apart from group '
      'invitations', () {
    final value = BridgeNotificationSources.parse(
      _body({'spaceMessageMode': 'doNotDisturb'}),
    );
    final messages = value.sources.singleWhere(
      (source) => source.sourceRef == 'spaceMessages',
    );
    expect(messages.mode, NotificationSourceMode.doNotDisturb);
    expect(
      value.sources.singleWhere((source) => source.sourceRef == 'groups').mode,
      NotificationSourceMode.normal,
    );
  });

  test('an older Host without the mode shows no row', () {
    final value = BridgeNotificationSources.parse(_body());
    expect(
      value.sources.where((source) => source.sourceRef == 'spaceMessages'),
      isEmpty,
    );
  });
}
