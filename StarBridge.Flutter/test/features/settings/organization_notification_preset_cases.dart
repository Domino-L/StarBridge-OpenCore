part of 'organization_notification_options_test.dart';

void _notificationPresetTests() {
  final save = find.byKey(const Key('organization-notification-save-options'));
  _communityPresetTests(save);
  for (final fleet in [true]) {
    final ref = fleet ? _official : _community;
    for (final theme in [AppearanceMode.light, AppearanceMode.dark]) {
      testWidgets('420px preset and switch drafts fleet=$fleet theme=$theme', (
        tester,
      ) async {
        size(tester, const Size(420, 780));
        final port = _Port();
        addTearDown(port.events.close);
        final pane = OrganizationNotificationPane(
          create: () => port,
          mainFleet: fleet,
          communityCode: fleet ? null : 'SYNTHETIC',
        );
        await tester.pumpWidget(
          app(fleet ? pane : SingleChildScrollView(child: pane), theme),
        );
        await tester.pumpAndSettle();
        NotificationOrganizationControls draft() =>
            tester.widget(find.byType(NotificationOrganizationControls));
        Future<void> choose(String label) =>
            tapOrganizationControl(tester, organizationSegment(ref, label));
        Future<void> toggle(String item) =>
            tapOrganizationControl(tester, organizationSwitch(ref, item));
        final items = ['chat', 'announcement', if (!fleet) 'tasks'];
        void check(OrganizationPreset preset, List<String> enabled) {
          expect(tester.takeException(), isNull);
          expect(selectedPreset(tester, ref), preset);
          expect(
            find.byKey(Key('notification-source-mode-$ref')),
            findsNothing,
          );
          expect(find.text('仅关键变化'), findsNothing);
          expect(
            find.byKey(Key('organization-tasks-$ref')),
            fleet ? findsNothing : findsOneWidget,
          );
          for (final item in items) {
            expect(
              switchValue(tester, ref, item),
              enabled.contains(item),
              reason: item,
            );
          }
          final rect = tester.getRect(organizationPresetControl(ref));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(420));
          expect(port.writes, isEmpty);
        }

        check(OrganizationPreset.all, items);
        await choose('自定义');
        check(OrganizationPreset.all, items);
        expect(draft().value, const NotificationOrganizationOptions());
        expect(await confirmOrganizationNotificationLeave(), isTrue);
        await toggle('quiet');
        await tester.enterText(
          find.byKey(Key('organization-quiet-start-$ref')),
          '21:15',
        );
        await tester.pumpAndSettle();
        check(OrganizationPreset.all, items);
        await toggle('chat');
        check(OrganizationPreset.custom, items.skip(1).toList());
        final custom = draft().value;
        expect(custom.chat, NotificationChatMode.disabled);
        expect(custom.announcement, NotificationChatMode.enabled);
        expect(custom.startMinute, 1275);
        await choose('免打扰');
        check(OrganizationPreset.off, []);
        expect(draft().mode, NotificationSourceMode.doNotDisturb);
        expect(draft().value, custom);
        for (final id in ['quiet', 'quiet-start', 'quiet-end']) {
          expect(find.byKey(Key('organization-$id-$ref')), findsNothing);
        }
        await choose('自定义');
        check(OrganizationPreset.off, []);
        expect(draft().value, custom);
        await toggle('chat');
        check(OrganizationPreset.custom, ['chat']);
        expect(draft().mode, NotificationSourceMode.normal);
        expect(switchValue(tester, ref, 'quiet'), isTrue);
        expect(
          tester
              .widget<TextField>(
                find.byKey(Key('organization-quiet-start-$ref')),
              )
              .controller!
              .text,
          '21:15',
        );
        await toggle('chat');
        check(OrganizationPreset.off, []);
        await choose('提醒');
        check(OrganizationPreset.all, items);
        expect(draft().mode, NotificationSourceMode.normal);
        expect(
          draft().value,
          const NotificationOrganizationOptions(
            announcement: NotificationChatMode.enabled,
            quietEnabled: true,
            startMinute: 1275,
          ),
        );
        if (!fleet) {
          await toggle('tasks');
          check(OrganizationPreset.custom, ['chat', 'announcement']);
          expect(draft().value.tasks, isFalse);
          await toggle('tasks');
          check(OrganizationPreset.all, items);
        }
        await tapOrganizationControl(tester, save);
        expect(port.writes.single, {ref: draft().value});
        expect(port.value.revision, 1);
        expect(await confirmOrganizationNotificationLeave(), isTrue);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'preset stays local through stay and discard, saves only on demand fleet=$fleet',
      (tester) async {
        size(tester, const Size(1100, 960));
        final port = _Port();
        addTearDown(port.events.close);
        await tester.pumpWidget(
          app(
            OrganizationNotificationPane(
              create: () => port,
              mainFleet: fleet,
              communityCode: fleet ? null : 'SYNTHETIC',
            ),
          ),
        );
        await tester.pumpAndSettle();
        final mute = organizationSegment(ref, '免打扰');
        await tapOrganizationControl(tester, mute);
        for (final discard in [false, true]) {
          expect(selectedPreset(tester, ref), OrganizationPreset.off);
          expect(port.writes, isEmpty);
          expect(port.value.modes[ref], NotificationSourceMode.normal);
          final leave = confirmOrganizationNotificationLeave();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('organization-notification-draft-leave')),
            findsOneWidget,
          );
          await tapOrganizationControl(
            tester,
            find.byKey(Key('organization-notification-draft-leave-$discard')),
          );
          expect(await leave, discard);
        }
        expect(selectedPreset(tester, ref), OrganizationPreset.all);
        expect(await confirmOrganizationNotificationLeave(), isTrue);
        await tapOrganizationControl(tester, mute);
        expect(port.writes, isEmpty);
        await tapOrganizationControl(tester, save);
        expect(port.writes.single, isEmpty);
        expect(port.value.modes[ref], NotificationSourceMode.doNotDisturb);
        expect(
          port.value.modes[fleet ? _community : _official],
          NotificationSourceMode.normal,
        );
        expect(selectedPreset(tester, ref), OrganizationPreset.off);
        expect(await confirmOrganizationNotificationLeave(), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

// A community applies the reminder choice at once; switches and hours wait.
void _communityPresetTests(Finder save) {
  final ref = _community;
  for (final theme in [AppearanceMode.light, AppearanceMode.dark]) {
    testWidgets('420px community preset saves at once theme=$theme', (
      tester,
    ) async {
      size(tester, const Size(420, 780));
      final port = _Port();
      addTearDown(port.events.close);
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: OrganizationNotificationPane(
              create: () => port,
              communityCode: 'SYNTHETIC',
            ),
          ),
          theme,
        ),
      );
      await tester.pumpAndSettle();
      Future<void> choose(String label) =>
          tapOrganizationControl(tester, organizationSegment(ref, label));
      Future<void> toggle(String item) =>
          tapOrganizationControl(tester, organizationSwitch(ref, item));
      await choose('免打扰');
      expect(port.value.modes[ref], NotificationSourceMode.doNotDisturb);
      expect(port.value.revision, 1);
      expect(selectedPreset(tester, ref), OrganizationPreset.off);
      expect(await confirmOrganizationNotificationLeave(), isTrue);
      await choose('提醒');
      expect(port.value.modes[ref], NotificationSourceMode.normal);
      expect(port.value.revision, 2);
      expect(selectedPreset(tester, ref), OrganizationPreset.all);
      // A switch and the hours stay unsaved until the button.
      await toggle('quiet');
      await toggle('tasks');
      expect(port.value.revision, 2);
      expect(selectedPreset(tester, ref), OrganizationPreset.custom);
      // The choice saves itself, replaces the switch and keeps the hours.
      await choose('免打扰');
      await choose('提醒');
      expect(port.value.revision, 4);
      expect(switchValue(tester, ref, 'tasks'), isTrue);
      expect(switchValue(tester, ref, 'quiet'), isTrue);
      await tapOrganizationControl(tester, save);
      expect(port.value.revision, 5);
      expect(port.writes.last[ref]!.quietEnabled, isTrue);
      expect(await confirmOrganizationNotificationLeave(), isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
