import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/presence/manual_presence_widgets.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/tray/tray_surface_snapshot.dart';
import 'package:starbridge_flutter/app/tray/tray_surface_app.dart';
import 'package:starbridge_flutter/app/tray/tray_quick_panel.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_controller.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

import '../../features/onboarding/connection_mode_test.dart'
    show ModePort, modeFact;
import '../tray_quick_panel_test.dart' show app;
import '../tray_surface_test.dart' show native;

void main() {
  testWidgets(
    'pending physical exit is observed until terminal receipt without another write',
    (tester) async {
      final port = ModePort(), mode = ConnectionModeController(port);
      final initialRead = mode.refresh();
      await tester.pump(const Duration(milliseconds: 1));
      await initialRead;
      final writing = mode.enterOffline();
      port.current = modeFact('switching');
      port.pending!.completeError(TimeoutException('Observer expired'));
      expect(await writing, false);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(mode.snapshot.state, ConnectionModeState.switching);
      port.current = modeFact('offline');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(mode.snapshot.isOffline, true);
      expect(port.writes, [4]);
      expect(mode.busy, false);
      final reads = port.reads;
      await tester.pump(const Duration(seconds: 8));
      expect(port.reads, reads);
      mode.dispose();
      await port.events.close();
    },
  );
  testWidgets('held initial tray receipt cannot replace a newer pushed owner', (
    tester,
  ) async {
    const channel = MethodChannel('starbridge/tray-surface');
    final ready = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      return call.method == 'ready' ? ready.future : null;
    });
    await tester.binding.setSurfaceSize(const Size(336, 650));
    await tester.pumpWidget(const TraySurfaceApp());
    await tester.pump();
    const online = TraySurfaceSnapshot(
      scope: 8,
      revision: 2,
      state: TrayQuickPanelState(runtime: TrayRuntimeState.running),
      presence: PresenceVisibility.online,
      connectionMode: ConnectionModeState.online,
      canEnterOffline: true,
      reduceMotion: true,
    );
    await native(tester.binding, channel.name, 'snapshot', online.toMap());
    await tester.pumpAndSettle();
    ready.complete(
      const TraySurfaceSnapshot(
        scope: 7,
        revision: 1,
        state: TrayQuickPanelState(runtime: TrayRuntimeState.running),
        connectionMode: ConnectionModeState.offline,
        reduceMotion: true,
      ).toMap(),
    );
    await tester.pumpAndSettle();
    // The newer pushed owner (online) stays: the offline segment is not
    // selected, so it shows no dot.
    expect(
      find.byKey(const ValueKey('tray-presence-dot-manual-presence-offline')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.binding.setSurfaceSize(null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en'),
  ]) {
    testWidgets(
      'saved local state is indicated without a mode action $locale',
      (tester) async {
        final port = ModePort()..current = modeFact('offline');
        final mode = ConnectionModeController(port);
        final source = ValueNotifier(
          const ManualPresenceSnapshot(
            scope: 7,
            confirmedMode: PresenceVisibility.online,
            canChange: true,
          ),
        );
        final control = ManualPresenceController(
          source: source,
          connectionMode: mode,
          write: (_, _) async {},
        );
        await tester.runAsync(mode.refresh);
        await tester.pumpWidget(
          app(
            SizedBox(
              width: 280,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ManualPresenceBadge(controller: control),
                  ManualPresenceChoices(controller: control),
                ],
              ),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        final colors = tester
            .element(find.byType(ManualPresenceBadge))
            .tokens
            .colors;
        expect(find.byKey(const Key('manual-presence-offline')), findsNothing);
        final restoreLabel = switch (locale.countryCode) {
          'CN' => '恢复在线',
          'TW' => '恢復上線',
          _ => 'Go back online',
        };
        expect(find.text(restoreLabel), findsNothing);
        final label = tester.widget<Text>(
          find.byKey(const Key('manual-presence-self')),
        );
        expect(label.style!.color, colors.danger);
        expect(control.selfKey, 'presence.manualOffline');
        expect(port.writes, isEmpty);
        expect(menuPresenceColor('manualOffline'), colors.danger);
        expect(menuPresenceColor('offline'), colors.offline);
        expect(menuPresenceColor('invisible'), colors.offline);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        control.dispose();
        source.dispose();
        mode.dispose();
        await port.events.close();
      },
    );
  }
  test('tray mode projection retains backward compatibility but rejects contradictions', () {
    const sample = TraySurfaceSnapshot(
      scope: 7,
      state: TrayQuickPanelState(runtime: TrayRuntimeState.running),
      connectionMode: ConnectionModeState.offline,
    );
    expect(
      TraySurfaceSnapshot.parse(sample.toMap()).connectionMode,
      ConnectionModeState.offline,
    );
    final old = sample.toMap()
      ..remove('connectionMode')
      ..remove('canEnterOffline');
    expect(
      TraySurfaceSnapshot.parse(old).connectionMode,
      ConnectionModeState.unsupported,
    );
    expect(
      () => TraySurfaceSnapshot.parse({
        ...sample.toMap(),
        'canEnterOffline': true,
      }),
      throwsFormatException,
    );
    expect(
      () => TraySurfaceSnapshot.parse({
        ...sample.toMap(),
        'connectionMode': 'invented',
      }),
      throwsFormatException,
    );
    expect(
      () =>
          TraySurfaceSnapshot.parse({...sample.toMap(), 'canEnterOffline': 1}),
      throwsFormatException,
    );
  });
}
