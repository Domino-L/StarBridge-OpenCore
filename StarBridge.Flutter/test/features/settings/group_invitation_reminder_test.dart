// D389: SCM Core group invitations are counted apart from room invitations and
// read as group reminders; a mixed reminder keeps the room wording.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/notifications/local_notification_content.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_settings_adapter.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_sources.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  test('the Host reminder carries group invitations apart', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(() async {
      await session.close();
      await pair.host.close();
    });
    final adapter = BridgeNotificationSettingsAdapter(session);
    final received = <LocalRoomReminder?>[];
    final subscription = adapter.reminders.listen(received.add);
    addTearDown(subscription.cancel);

    adapter.onRoomReminder({
      'schemaVersion': 1,
      'revision': 3,
      'invitations': 0,
      'applications': 0,
      'groupInvitations': 2,
    });
    adapter.onRoomReminder({
      'schemaVersion': 1,
      'revision': 3,
      'invitations': 0,
      'applications': 0,
      'groupInvitations': 'two',
    });
    adapter.onRoomReminder({
      'schemaVersion': 1,
      'revision': 3,
      'invitations': 1,
      'applications': 0,
    });
    await pumpEventQueue();

    expect(
      received,
      hasLength(2),
      reason: 'a malformed group count is dropped',
    );
    expect(received.first!.groupInvitations, 2);
    expect(received.first!.invitations, 0);
    expect(received.last!.groupInvitations, 0);

    final zh = AppStrings.resolve(const Locale('zh', 'CN'));
    final groups = localNotificationContent(
      zh,
      received.first!,
      NotificationPreviewMode.fullContent,
    );
    expect(groups.title, '群邀请');
    expect(groups.message, contains('2'));
    final hidden = localNotificationContent(
      zh,
      received.first!,
      NotificationPreviewMode.hiddenDetails,
    );
    expect(hidden.title, isNot('群邀请'), reason: 'hidden details stay generic');
    final room = localNotificationContent(
      zh,
      received.last!,
      NotificationPreviewMode.fullContent,
    );
    expect(room.title, isNot('群邀请'));

    // A mixed reminder keeps the room wording and adds the group count.
    const mixed = LocalRoomReminder(3, 1, 0, groupInvitations: 2);
    final mixedFull = localNotificationContent(
      zh,
      mixed,
      NotificationPreviewMode.fullContent,
    );
    expect(mixedFull.title, isNot('群邀请'));
    expect(mixedFull.message, contains('新群邀请 2'));
    final mixedSource = localNotificationContent(
      zh,
      mixed,
      NotificationPreviewMode.sourceOnly,
    );
    expect(mixedSource.message, contains('群邀请'));
  });

  test('group invitations are their own notification source', () {
    final value = BridgeNotificationSources.parse({
      'schemaVersion': 1,
      'revision': 4,
      'sources': const [],
      'roomMode': 'normal',
      'friendMode': 'normal',
      'directMessageMode': 'normal',
      'groupMode': 'doNotDisturb',
    });
    final groups = value.sources.singleWhere(
      (source) => source.sourceRef == 'groups',
    );
    expect(groups.mode, NotificationSourceMode.doNotDisturb);
    expect(
      value.sources.singleWhere((source) => source.sourceRef == 'room').mode,
      NotificationSourceMode.normal,
    );
  });
}
