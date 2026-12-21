import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_row.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_activation_origin.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_scope_sections.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';

import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/design_system/icons/native_dropdown_indicator_icon.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';

import 'dart:async';

import '../../features/settings/local_privacy_page_test.dart'
    show scopeCheckbox;
import '../../features/settings/community_sharing_test.dart'
    show SharingFixture, target;
import 'interaction_batch3i_test.dart' show scopedApp;
import '../../features/settings/event_sharing_controller_test.dart' as events;
import 'interaction_batch3o_test.dart' as presets;

Widget scopeApp(
  LocalPrivacyController c,
  InteractionSuite suite,
  String kind, {
  bool reduce = false,
  bool light = false,
}) => scopedApp(
  ListenableBuilder(
    listenable: c,
    builder: (_, _) => SingleChildScrollView(
      child: kind == 'room'
          ? LocalPrivacyRoomSection(controller: c)
          : LocalPrivacyOrganizationsSection(controller: c),
    ),
  ),
  suite,
  reduce: reduce,
  light: light,
);

Finder scopeAudience(String scope, String id) => find.byWidgetPredicate(
  (w) =>
      w is StarBridgeSwitch &&
      w.controlKey == Key('privacy-scope-$scope-checkbox-$id'),
);

Future<void> toggle(
  WidgetTester t,
  Finder row,
  String source, {
  bool settle = true,
}) async {
  await t.ensureVisible(row);
  await t.pump();
  if (source == 'pointer') {
    await t.tapAt(t.getCenter(row));
  } else if (source == 'reader') {
    final node = t.getSemantics(row);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.tap,
    );
  } else if (t.widget(row) is StarBridgeCheckboxTile) {
    final native = find.descendant(of: row, matching: find.byType(Checkbox));
    final suite = find.descendant(
      of: row,
      matching: find.byType(SuiteCheckbox),
    );
    final focus = native.evaluate().isNotEmpty
        ? t.widget<Checkbox>(native).focusNode!
        : t.widget<SuiteCheckbox>(suite).focusNode!;
    focus.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
  } else {
    final target = find.descendant(
      of: row,
      matching: find.byType(SuitePressable),
    );
    expect(target, findsOneWidget);
    final focus = t.widget<SuitePressable>(target).focusNode!;
    expect(focus.canRequestFocus, isTrue);
    focus.requestFocus();
    await t.pump();
    expect(FocusManager.instance.primaryFocus, same(focus));
    await t.sendKeyEvent(LogicalKeyboardKey.space);
  }
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
    await t.pump();
  }
}

Future<void> clean(
  WidgetTester t,
  LocalPrivacyController c,
  SharingFixture p,
) async {
  await t.pumpWidget(const SizedBox());
  await t.pump();
  c.dispose();
  await t.runAsync(p.close);
}

void main() {
  for (final suite in InteractionSuite.values) {
    adjacent(suite);
    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets(
        '$suite $source room field and audience keep draft-only ownership',
        (t) async {
          final p = SharingFixture(),
              c = LocalPrivacyController(p),
              semantics = t.ensureSemantics();
          try {
            await c.refresh();
            await t.pumpWidget(scopeApp(c, suite, 'room'));
            await t.pumpAndSettle();
            expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(4));
            expect(find.byType(StarBridgeSwitch), findsOneWidget);
            final fields = c.draft!.roomFields,
                audience = c.draft!.roomAllMembersCanView;
            await toggle(t, scopeCheckbox('room', 'presence'), source);
            expect(c.draft!.roomFields, fields ^ 1);
            await toggle(t, scopeAudience('room', 'members'), source);
            expect(c.draft!.roomAllMembersCanView, !audience);
            expect(c.draft!.roomFields, fields ^ 1);
            expect(p.writes, 0);
            expect(p.applies, 0);
          } finally {
            await clean(t, c, p);
            semantics.dispose();
          }
        },
      );
      testWidgets(
        '$suite $source organization field and all-members preserve mutual exclusion',
        (t) async {
          final p = SharingFixture(),
              c = LocalPrivacyController(p),
              semantics = t.ensureSemantics();
          try {
            await c.refresh();
            c.enableCommunityChoices();
            c.editCommunity(
              target('A')
                  .choice(fields: 3)
                  .copyWith(
                    allMembersCanView: false,
                    administratorsCanView: true,
                  ),
            );
            await t.pumpWidget(scopeApp(c, suite, 'organization'));
            await t.pumpAndSettle();
            expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(8));
            await toggle(t, scopeCheckbox('A', 'presence'), source);
            expect(c.draft!.communities!.single.fields, 2);
            await toggle(t, scopeAudience('A', 'members'), source);
            final value = c.draft!.communities!.single;
            expect(value.allMembersCanView, isTrue);
            expect(value.administratorsCanView, isFalse);
            expect(value.fields, 2);
            final admins = t.widget<StarBridgeSwitch>(
              scopeAudience('A', 'administrators'),
            );
            expect(admins.onChanged, isNull);
            expect(p.writes, 0);
            expect(p.applies, 0);
          } finally {
            await clean(t, c, p);
            semantics.dispose();
          }
        },
      );
      testWidgets(
        '$suite $source event enable preserves selected mask while off',
        (t) async {
          var choice = const EventSharingChoice(
            enabled: false,
            selectedTypes: 36,
          );
          var changes = 0;
          final origins = <InteractionSource>[];
          final semantics = t.ensureSemantics();
          try {
            await t.pumpWidget(
              scopedApp(
                StatefulBuilder(
                  builder: (context, setState) => SingleChildScrollView(
                    child: EventScopeEditor(
                      scopeKey: 'test-event',
                      title: 'Events',
                      description: 'Separate consent',
                      choice: choice,
                      canEdit: true,
                      onChanged: (apply) => setState(() {
                        choice = apply(choice);
                        changes++;
                        origins.add(
                          StarBridgeActivationOrigin.sourceOf(context),
                        );
                      }),
                    ),
                  ),
                ),
                suite,
              ),
            );
            await t.pumpAndSettle();
            expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(5));
            expect(
              t
                  .widgetList<StarBridgeCheckboxTile>(
                    find.byType(StarBridgeCheckboxTile),
                  )
                  .every((w) => w.onChanged == null),
              isTrue,
            );
            await toggle(
              t,
              scopeAudience('test-event', 'events-enabled'),
              source,
            );
            expect(choice.enabled, isTrue);
            expect(choice.selectedTypes, 36);
            await toggle(t, scopeCheckbox('test-event', 'life'), source);
            expect(choice.selectedTypes, 4);
            await toggle(
              t,
              scopeAudience('test-event', 'events-enabled'),
              source,
            );
            expect(choice.enabled, isFalse);
            expect(choice.selectedTypes, 4);
            expect(choice.effectiveTypes, 0);
            expect(changes, 3);
            expect(
              origins,
              List.filled(
                3,
                source == 'pointer'
                    ? InteractionSource.pointer
                    : InteractionSource.keyboard,
              ),
            );
          } finally {
            await t.pumpWidget(const SizedBox());
            await t.pump();
            semantics.dispose();
          }
        },
      );
    }
  }
}

class HeldSave extends SharingFixture {
  Completer<LocalPrivacySnapshot>? held;
  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings value) =>
      held?.future ?? super.save(value);
}

class _ActivePresetSecondPort extends presets.Port {
  @override
  OverlayWorkspaceSnapshot get snapshot {
    final base = super.snapshot;
    return OverlayWorkspaceSnapshot.available(
      revision: base.revision!,
      storageState: base.storageState!,
      activePresetId: base.activePresetId!,
      renderMode: base.renderMode!,
      appearances: base.appearances,
      hotkey: base.hotkey!,
      settings: base.settings!,
      layout: base.layout,
      presets: base.presets.reversed.toList(),
      sourcePresetsEnabled: base.sourcePresetsEnabled,
    );
  }
}

void adjacent(InteractionSuite suite) {
  testWidgets('$suite preset caret remains inside the actual menu hit target', (
    t,
  ) async {
    final port = presets.Port();
    await presets.mount(t, port, suite);
    try {
      final selector = find.byKey(
        const ValueKey('overlay-preset-selector-one'),
      );
      final caret = find.descendant(
        of: selector,
        matching: suite == InteractionSuite.standard
            ? find.byType(NativeDropdownIndicatorIcon)
            : find.byWidgetPredicate(
                (w) =>
                    w is StarBridgeIcon &&
                    w.semantic == StarBridgeIconSemantic.menuDown,
              ),
      );
      expect(caret, findsOneWidget);
      if (suite == InteractionSuite.standard) {
        expect(t.getSize(selector), const Size(200, 44));
      }
      await t.tapAt(t.getCenter(caret));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<Object>('overlay-preset-select-two')),
        findsOneWidget,
      );
      expect(port.writes, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await t.pump();
      expect(
        find.byKey(const ValueKey<Object>('overlay-preset-select-two')),
        findsNothing,
      );
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.pump();
    }
  });
  testWidgets('$suite keyboard preset menu focuses the active second item', (
    t,
  ) async {
    final port = _ActivePresetSecondPort();
    final (module, _) = await presets.mount(t, port, suite);
    try {
      final snapshot = module.projection.value.snapshot!;
      expect(snapshot.presets.map((preset) => preset.id), ['two', 'one']);
      expect(snapshot.activePresetId, 'one');

      final selector = find.byKey(
        const ValueKey('overlay-preset-selector-one'),
      );
      final triggerFocus = t.widget<StarBridgeActionRow>(selector).focusNode!;
      triggerFocus.requestFocus();
      await t.pump();
      expect(triggerFocus.hasPrimaryFocus, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();

      FocusNode itemFocus(String id) {
        final item = find.byKey(ValueKey<Object>('overlay-preset-select-$id'));
        return suite == InteractionSuite.standard
            ? t.widget<MenuItemButton>(item).focusNode!
            : t.widget<SuitePressable>(item).focusNode!;
      }

      expect(itemFocus('one').hasPrimaryFocus, isTrue);
      expect(itemFocus('two').hasFocus, isFalse);

      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<Object>('overlay-preset-select-one')),
        findsNothing,
      );
      expect(port.writes, isEmpty);
      expect(module.projection.value.snapshot!.activePresetId, 'one');
    } finally {
      await t.pumpWidget(const SizedBox());
      await t.pump();
    }
  });
  testWidgets(
    '$suite cancelled returning pointer press never commits and can retry',
    (t) async {
      final p = SharingFixture(), c = LocalPrivacyController(p);
      try {
        await c.refresh();
        await t.pumpWidget(scopeApp(c, suite, 'room'));
        await t.pumpAndSettle();
        await toggle(t, scopeCheckbox('room', 'presence'), 'keyboard');
        await toggle(t, scopeCheckbox('room', 'ship'), 'keyboard');
        final fields = c.draft!.roomFields;
        final row = scopeCheckbox('room', 'presence');
        await t.ensureVisible(row);
        await t.pump();
        final gesture = await t.startGesture(t.getCenter(row));
        await t.pump(const Duration(milliseconds: 16));
        await gesture.cancel();
        await t.pumpAndSettle();
        expect(c.draft!.roomFields, fields);
        await toggle(t, scopeCheckbox('room', 'presence'), 'pointer');
        expect(c.draft!.roomFields, fields ^ 1);
        expect(p.writes, 0);
      } finally {
        await clean(t, c, p);
      }
    },
  );
  testWidgets(
    '$suite returning pointer press remains intact across a painted focus frame',
    (t) async {
      final p = SharingFixture(), c = LocalPrivacyController(p);
      try {
        await c.refresh();
        await t.pumpWidget(scopeApp(c, suite, 'room'));
        await t.pumpAndSettle();
        await toggle(t, scopeCheckbox('room', 'presence'), 'keyboard');
        await toggle(t, scopeCheckbox('room', 'ship'), 'keyboard');
        final fields = c.draft!.roomFields;
        final row = scopeCheckbox('room', 'presence');
        await t.ensureVisible(row);
        await t.pump();
        final gesture = await t.startGesture(t.getCenter(row));
        await t.pump(const Duration(milliseconds: 16));
        await gesture.up();
        await t.pump(const Duration(milliseconds: 16));
        expect(c.draft!.roomFields, fields ^ 1);
        expect(t.binding.hasScheduledFrame, isTrue);
        await t.pumpAndSettle();
        expect(p.writes, 0);
      } finally {
        await clean(t, c, p);
      }
    },
  );
  for (final source in ['keyboard', 'reader']) {
    testWidgets(
      '$suite $source field and audience complete without animation tail',
      (t) async {
        final p = SharingFixture(),
            c = LocalPrivacyController(p),
            semantics = t.ensureSemantics();
        try {
          await c.refresh();
          await t.pumpWidget(scopeApp(c, suite, 'room'));
          await t.pumpAndSettle();
          final fields = c.draft!.roomFields,
              audience = c.draft!.roomAllMembersCanView;
          await toggle(
            t,
            scopeCheckbox('room', 'presence'),
            source,
            settle: false,
          );
          expect(c.draft!.roomFields, fields ^ 1);
          expect(t.binding.hasScheduledFrame, isFalse);
          await toggle(
            t,
            scopeAudience('room', 'members'),
            source,
            settle: false,
          );
          expect(c.draft!.roomAllMembersCanView, !audience);
          expect(t.binding.hasScheduledFrame, isFalse);
          expect(p.writes, 0);
        } finally {
          await clean(t, c, p);
          semantics.dispose();
        }
      },
    );
  }
  for (final source in ['pointer', 'keyboard', 'reader']) {
    testWidgets(
      '$suite $source real event page saves every gesture independently',
      (t) async {
        final h = events.Harness(), semantics = t.ensureSemantics();
        try {
          await t.runAsync(h.ready);
          await t.pumpWidget(
            scopedApp(
              EventSharingPage(
                session: h.session,
                controllerFactory: () => h.controller,
              ),
              suite,
            ),
          );
          await t.pumpAndSettle();
          expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(5));
          expect(h.writes, isEmpty);
          for (final control in [
            scopeAudience('event-room', 'events-enabled'),
            scopeCheckbox('event-room', 'life'),
            scopeAudience('event-room', 'events-enabled'),
            scopeAudience('event-room', 'events-enabled'),
          ]) {
            await toggle(t, control, source);
          }
          expect(h.writes, hasLength(4));
          expect(h.writes.map((w) => w.payload['expectedRevision']), [
            0,
            1,
            2,
            3,
          ]);
          expect(h.controller.choice(null).enabled, isTrue);
          expect(h.controller.choice(null).selectedTypes, 15);
          expect(
            (h.writes.last.payload['settings'] as Map)['communities'],
            isEmpty,
          );
          expect((h.writes.last.payload['settings'] as Map)['room'], {
            'enabled': true,
            'selectedTypes': 15,
          });
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.runAsync(h.close);
          semantics.dispose();
        }
      },
    );
    testWidgets(
      '$suite $source saving disables fields and failed save keeps exact draft',
      (t) async {
        final p = HeldSave(),
            c = LocalPrivacyController(p),
            semantics = t.ensureSemantics();
        try {
          await c.refresh();
          await t.pumpWidget(scopeApp(c, suite, 'room'));
          await t.pumpAndSettle();
          await toggle(t, scopeCheckbox('room', 'presence'), source);
          final draft = c.draft;
          p.held = Completer<LocalPrivacySnapshot>();
          final save = c.save();
          await t.pump();
          expect(
            t
                .widgetList<StarBridgeCheckboxTile>(
                  find.byType(StarBridgeCheckboxTile),
                )
                .every((w) => w.onChanged == null),
            isTrue,
          );
          expect(
            t.widget<StarBridgeSwitch>(find.byType(StarBridgeSwitch)).onChanged,
            isNull,
          );
          p.held!.completeError(StateError('refused'));
          expect(await save, isFalse);
          p.held = null;
          await t.pumpAndSettle();
          expect(identical(c.draft, draft), isTrue);
          expect(p.writes, 0);
          expect(p.applies, 0);
          expect(await c.save(), isTrue);
          await t.pumpAndSettle();
          expect(p.writes, 1);
        } finally {
          await clean(t, c, p);
          semantics.dispose();
        }
      },
    );
  }
  for (final light in [false, true]) {
    testWidgets(
      '$suite light=$light preserves theme accent and compact geometry',
      (t) async {
        final p = SharingFixture(), c = LocalPrivacyController(p);
        try {
          await c.refresh();
          await t.pumpWidget(scopeApp(c, suite, 'room', light: light));
          await t.pumpAndSettle();
          final row = find.byKey(
            const Key('privacy-scope-room-field-presence'),
          );
          final field = scopeCheckbox('room', 'presence');
          final raw = find.byKey(
            const Key('privacy-scope-room-switch-presence'),
          );
          final rect = t.getRect(row);
          final hit = t.getRect(field);
          expect(rect.height, inInclusiveRange(settingsRowMinHeight, 72));
          expect(hit.shortestSide, greaterThanOrEqualTo(32));
          expect(rect.contains(hit.center), isTrue);
          expect(t.widget<StarBridgeCheckboxTile>(field).activeColor, isNull);
          if (suite == InteractionSuite.standard) {
            expect(t.widget<Checkbox>(raw).activeColor, isNull);
          } else {
            expect(
              InteractionScope.of(t.element(raw)).palette.accent,
              InteractionScope.of(t.element(field)).palette.accent,
            );
          }
        } finally {
          await clean(t, c, p);
        }
      },
    );
  }
  testWidgets(
    '$suite placeholder fields have no activation or persistence path',
    (t) async {
      final semantics = t.ensureSemantics();
      try {
        await t.pumpWidget(
          scopedApp(const LocalPrivacyMainFleetPlaceholder(), suite),
        );
        await t.pumpAndSettle();
        expect(
          t
              .widgetList<StarBridgeCheckboxTile>(
                find.byType(StarBridgeCheckboxTile),
              )
              .every((w) => w.onChanged == null),
          isTrue,
        );
        final node = t.getSemantics(
          scopeCheckbox('official-fleet', 'presence'),
        );
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        semantics.dispose();
      }
    },
  );
  testWidgets(
    '$suite rapid active reversals update every request and live reduce stops feedback',
    (t) async {
      final p = SharingFixture(), c = LocalPrivacyController(p);
      try {
        await c.refresh();
        await t.pumpWidget(scopeApp(c, suite, 'room'));
        await t.pumpAndSettle();
        final row = scopeCheckbox('room', 'presence');
        // SuiteCheckbox animates only the check, so end the burst checked.
        await toggle(t, row, 'keyboard');
        expect(t.widget<StarBridgeCheckboxTile>(row).value, isFalse);
        final fields = c.draft!.roomFields;
        for (var i = 0; i < 5; i++) {
          await t.tapAt(t.getCenter(row));
          await t.pump(const Duration(milliseconds: 20));
          expect(c.draft!.roomFields, i.isEven ? fields ^ 1 : fields);
        }
        expect(t.binding.hasScheduledFrame, isTrue);
        await t.pumpWidget(scopeApp(c, suite, 'room', reduce: true));
        await t.pump();
        await t.pump();
        expect(t.binding.hasScheduledFrame, isFalse);
        expect(c.draft!.roomFields, fields ^ 1);
        expect(p.writes, 0);
        expect(p.applies, 0);
      } finally {
        await clean(t, c, p);
      }
    },
  );
}
