import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_hotkey_card.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_visor_rally_sample.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_common.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_port.dart';
import 'package:flutter/services.dart';

import '../../_support/overlay_loading_payload.dart';
import '../friends/social_layout_test.dart' show app;

// The 0.7.2 release installs no keyboard hook (user decision 2026-10-31), so
// settings have no safe hotkey switch and the wire has no field to turn one on.
void main() {
  const hotkey = {
    'binding': 'Alt+O',
    'enabled': true,
    'runtimeState': 'registered',
  };

  test('a hotkey save carries only what the Host reported', () {
    expect(OverlayWorkspaceHotkey.fromMap(hotkey).toUpdateMap(), {
      'binding': 'Alt+O',
      'enabled': true,
    });
    expect(
      () => OverlayWorkspaceHotkey.fromMap({...hotkey, 'registerHotKey': true}),
      throwsFormatException,
    );
  });

  test('the strict parsers do not know the removed fields', () {
    expect(
      () => OverlayWorkspaceHotkey.fromMap({...hotkey, 'safeHotkeys': true}),
      throwsFormatException,
    );
    for (final field in const [
      'safeHotkeys',
      'hotkeyMode',
      'hotkeyFallbackReason',
      'hotkeyHealth',
      'hotkeyMessage',
      'hotkeyRegistrationFailures',
    ]) {
      expect(
        () => OverlayRuntimeSnapshot.fromMap({
          ...loadingRuntimePayload,
          field: null,
        }),
        throwsFormatException,
        reason: field,
      );
    }
  });

  testWidgets('the hotkey card has no safe hotkey switch', (tester) async {
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: OverlayWorkspaceHotkeyCard(
            hotkey: OverlayWorkspaceHotkey.fromMap(hotkey),
            onBindingChanged: (_) {},
            onEnabledChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('overlay-hotkey-enabled')), findsOneWidget);
    expect(find.byKey(const Key('overlay-hotkey-safe')), findsNothing);
    expect(find.textContaining('安全热键'), findsNothing);
    expect(find.byKey(const Key('overlay-hotkey-register')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rally preview repaints with saved keys', (tester) async {
    NotificationSettingsProjection projection(RallyHotkeys keys) =>
        NotificationSettingsProjection.fromSnapshot(
          NotificationSettingsSnapshot.available(
            revision: 1,
            settings: NotificationSettingsValue.reviewDefaults(
              sourceRules: const [],
            ).copyWith(rallyHotkeys: keys),
          ),
        );
    final source = ValueNotifier(projection(defaultRallyHotkeys));
    await tester.pumpWidget(
      app(
        RallyHotkeyScope(
          notifier: source,
          child: const SizedBox(
            width: 400,
            height: 100,
            child: OverlayVisorRallySample(unit: 0.3),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(); // the app loads its strings first
    final paint = find.byWidgetPredicate(
      (widget) =>
          widget is CustomPaint && widget.painter is OverlayVisorRallyPainter,
    );
    String hint() =>
        (tester.widget<CustomPaint>(paint).painter! as OverlayVisorRallyPainter)
            .hint;
    expect(hint(), contains('Alt+8'));
    source.value = projection((accept: 'Shift+F2', decline: 'Ctrl+9'));
    await tester.pump();
    expect(hint(), contains('Shift+F2'));
    expect(hint(), contains('Ctrl+9'));
    await tester.pumpWidget(const SizedBox());
    source.dispose();
  });

  testWidgets('rally capture warns about game bindings and keeps the new key', (
    tester,
  ) async {
    RallyHotkeys keys = defaultRallyHotkeys;
    await tester.pumpWidget(
      app(
        StatefulBuilder(
          builder: (context, setState) => RallyHotkeySettingsCard(
            bindings: keys,
            enabled: true,
            keyBindings: _RallyGameBindings(),
            onChanged: (next) async {
              setState(() => keys = next);
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(); // the app loads its strings first
    await tester.tap(find.byKey(const Key('rally-hotkey-accept')));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(keys.accept, 'Alt+N');
    expect(find.textContaining('请求降落'), findsOneWidget);
    expect(find.textContaining('游戏也会收到按键'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rally-hotkey-defaults')));
    await tester.pumpAndSettle();
    expect(keys, defaultRallyHotkeys);
    expect(find.textContaining('请求降落'), findsNothing);
  });
  _inUseTests();
}

void _inUseTests() {
  for (final (state, expected) in [
    ('backup', '与信息浮层快捷键冲突，本次使用 Ctrl+Alt+8 / Ctrl+Alt+0。'),
    ('unavailable', '两组召集快捷键都与信息浮层快捷键冲突，召集时按键不可用，请修改。'),
  ]) {
    testWidgets(
      'the rally card says when the keys in use are not the saved ones: $state',
      (tester) async {
        await tester.pumpWidget(
          app(
            RallyHotkeySettingsCard(
              bindings: defaultRallyHotkeys,
              inUse: (
                accept: state == 'backup' ? 'Ctrl+Alt+8' : '',
                decline: state == 'backup' ? 'Ctrl+Alt+0' : '',
                state: state,
                conflict: 'information',
              ),
              enabled: true,
              onChanged: (_) async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(expected), findsOneWidget);
      },
    );
  }
  testWidgets('the saved pair in use needs no line', (tester) async {
    await tester.pumpWidget(
      app(
        RallyHotkeySettingsCard(
          bindings: defaultRallyHotkeys,
          inUse: (
            accept: 'Alt+8',
            decline: 'Alt+0',
            state: 'saved',
            conflict: null,
          ),
          enabled: true,
          onChanged: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rally-hotkey-in-use')), findsNothing);
  });
}

class _RallyGameBindings implements KeyBindingsPort {
  @override
  Future<KeyBindingsSnapshot> read(
    String channel,
    String language, {
    String? localization,
  }) async => const KeyBindingsSnapshot(
    state: 'available',
    channel: 'LIVE',
    maps: [
      KeyBindingMap('spaceship_general', [
        KeyBindingAction('v_fixture_landing', [
          KeyBindingEntry(
            device: 'keyboardMouse',
            instance: 1,
            input: 'lalt+n',
            customized: true,
          ),
        ], localizedName: '请求降落'),
      ]),
    ],
  );

  @override
  Future<void> saveView(KeyBindingsView view) async {}
}
