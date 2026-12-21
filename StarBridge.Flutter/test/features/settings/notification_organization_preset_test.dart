import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_options.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_preset.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';

const _on = NotificationChatMode.enabled;
const _off = NotificationChatMode.disabled;
const _inherit = NotificationChatMode.inherit;
const _normal = NotificationSourceMode.normal;
const _important = NotificationSourceMode.importantOnly;
const _dnd = NotificationSourceMode.doNotDisturb;

const _options = NotificationOrganizationOptions(
  chat: _inherit,
  announcement: _inherit,
  activity: _on,
  quietEnabled: true,
  startMinute: 1380,
  endMinute: 390,
);

OrganizationChoice _roundTrip(OrganizationChoice choice) => (
  mode: NotificationSourceMode.values.byName(choice.mode.name),
  options: NotificationOrganizationOptions.parse(choice.options.toWire()),
);

void main() {
  group('organization options', () {
    test(
      'missing chat and tasks use defaults without overriding saved choices',
      () {
        const defaults = NotificationOrganizationOptions();
        final old = defaults.toWire()..remove('tasks');
        old['typeRules'] = [
          {'type': 'announcement', 'mode': 'disabled'},
        ];
        expect(
          NotificationOrganizationOptions.parse(old),
          defaults.copyWith(announcement: _off),
        );
        final muted = defaults.copyWith(chat: _off).toWire()..remove('tasks');
        expect(NotificationOrganizationOptions.parse(muted).chat, _off);
        expect(NotificationOrganizationOptions.parse(muted).tasks, isTrue);
        expect(defaults.chat, _on);
      },
    );

    test('tasks are a row boolean and participate in copy and equality', () {
      final muted = _options.copyWith(tasks: false);
      expect(muted, isNot(_options));
      expect(muted.copyWith(tasks: true), _options);
      for (final options in [_options, muted]) {
        final row = options.toWire();
        expect(row['tasks'], options.tasks);
        expect((row['typeRules'] as List).map((t) => t['type']), [
          'chat',
          'announcement',
          'activity',
        ]);
        final read = NotificationOrganizationOptions.parse(row);
        expect(read, options);
        expect(read.hashCode, options.hashCode);
        expect(read.copyWith(chat: _off).tasks, options.tasks);
      }
    });

    test('non-boolean tasks are invalid', () {
      for (final invalid in [null, 0, 'false']) {
        expect(
          () => NotificationOrganizationOptions.parse({
            ..._options.toWire(),
            'tasks': invalid,
          }),
          throwsFormatException,
        );
      }
    });
  });

  for (final fleet in [false, true]) {
    group('organization presets fleet=$fleet', () {
      test('normal shows each choice and classifies every combination', () {
        for (final chat in NotificationChatMode.values) {
          for (final announcement in NotificationChatMode.values) {
            for (final tasks in [false, true]) {
              final choice = (
                mode: _normal,
                options: _options.copyWith(
                  chat: chat,
                  announcement: announcement,
                  tasks: tasks,
                ),
              );
              expect(organizationSwitches(choice, fleet: fleet), (
                chat: chat != _off,
                announcement: announcement != _off,
                tasks: !fleet && tasks,
              ));
              final applicable = [
                chat != _off,
                announcement != _off,
                if (!fleet) tasks,
              ];
              final expected = !applicable.contains(false)
                  ? OrganizationPreset.all
                  : !applicable.contains(true)
                  ? OrganizationPreset.off
                  : OrganizationPreset.custom;
              expect(organizationPreset(choice, fleet: fleet), expected);
              expect(_roundTrip(choice), choice);
            }
          }
        }
      });

      test('importantOnly leaves only applicable tasks visible', () {
        for (final tasks in [false, true]) {
          final choice = (
            mode: _important,
            options: _options.copyWith(tasks: tasks),
          );
          expect(organizationSwitches(choice, fleet: fleet), (
            chat: false,
            announcement: false,
            tasks: !fleet && tasks,
          ));
          expect(
            organizationPreset(choice, fleet: fleet),
            !fleet && tasks
                ? OrganizationPreset.custom
                : OrganizationPreset.off,
          );
          expect(_roundTrip(choice), choice);
        }
      });

      test(
        'off retains details, custom preserves mode, all resets details',
        () {
          final choice = (
            mode: _important,
            options: _options.copyWith(chat: _off, tasks: false),
          );
          expect(
            applyOrganizationPreset(
              choice,
              OrganizationPreset.custom,
              fleet: fleet,
            ),
            choice,
          );
          final all = applyOrganizationPreset(
            choice,
            OrganizationPreset.all,
            fleet: fleet,
          );
          expect(all, (
            mode: _normal,
            options: _options.copyWith(
              chat: _on,
              announcement: _on,
              tasks: true,
            ),
          ));
          expect(organizationPreset(all, fleet: fleet), OrganizationPreset.all);
          final muted = applyOrganizationPreset(
            all,
            OrganizationPreset.off,
            fleet: fleet,
          );
          expect(muted, (mode: _dnd, options: all.options));
          expect(organizationSwitches(muted, fleet: fleet), (
            chat: false,
            announcement: false,
            tasks: false,
          ));
          expect(
            organizationPreset(muted, fleet: fleet),
            OrganizationPreset.off,
          );
          expect(_roundTrip(muted), muted);
          expect(
            applyOrganizationPreset(
              muted,
              OrganizationPreset.all,
              fleet: fleet,
            ),
            all,
          );
        },
      );

      test('chat from importantOnly does not enable announcements', () {
        const choice = (mode: _important, options: _options);
        final edited = setOrganizationItem(
          choice,
          OrganizationItem.chat,
          true,
          fleet: fleet,
        );
        expect(edited, (
          mode: _normal,
          options: _options.copyWith(chat: _on, announcement: _off),
        ));
        expect(
          organizationPreset(edited, fleet: fleet),
          OrganizationPreset.custom,
        );
        expect(_roundTrip(edited), edited);
      });

      test(
        'editing from off writes visible switches and last off restores DND',
        () {
          const choice = (mode: _dnd, options: _options);
          final edited = setOrganizationItem(
            choice,
            OrganizationItem.announcement,
            true,
            fleet: fleet,
          );
          expect(edited, (
            mode: _normal,
            options: _options.copyWith(
              chat: _off,
              announcement: _on,
              tasks: fleet,
            ),
          ));
          final muted = setOrganizationItem(
            edited,
            OrganizationItem.announcement,
            false,
            fleet: fleet,
          );
          expect(muted, (
            mode: _dnd,
            options: _options.copyWith(
              chat: _off,
              announcement: _off,
              tasks: fleet,
            ),
          ));
          expect(_roundTrip(muted), muted);
        },
      );
    });
  }

  test('organization presets community tasks can be the only active item', () {
    const choice = (mode: _dnd, options: _options);
    final edited = setOrganizationItem(
      choice,
      OrganizationItem.tasks,
      true,
      fleet: false,
    );
    expect(edited, (
      mode: _normal,
      options: _options.copyWith(chat: _off, announcement: _off, tasks: true),
    ));
    expect(organizationPreset(edited, fleet: false), OrganizationPreset.custom);
    final muted = setOrganizationItem(
      edited,
      OrganizationItem.tasks,
      false,
      fleet: false,
    );
    expect(muted.mode, _dnd);
    expect(muted.options.tasks, isFalse);
    expect(_roundTrip(muted), muted);
  });

  test('organization presets fleet edits leave hidden tasks unchanged', () {
    final choice = (mode: _normal, options: _options.copyWith(tasks: false));
    expect(
      setOrganizationItem(choice, OrganizationItem.tasks, true, fleet: true),
      choice,
    );
    final edited = setOrganizationItem(
      choice,
      OrganizationItem.chat,
      false,
      fleet: true,
    );
    expect(edited, (
      mode: _normal,
      options: _options.copyWith(chat: _off, announcement: _on, tasks: false),
    ));
    expect(_roundTrip(edited), edited);
  });
}
