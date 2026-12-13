import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_page.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_monitor_panel.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_port.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_save_bar.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_request_operation.dart';

import 'exec_hangar_presets.dart';

const _readError = '读取提醒设置失败，请刷新后再试。';
const _hostBusy = '主机正忙，没有保存。稍后再保存一次。';
const _checking = '不确定有没有保存成功，正在重新读取…';
const _unconfirmed = '保存结果未知，请刷新后再试。';
const _notSaved = '没有保存上，可以再保存一次。';
const _conflict = '提醒设置已更新。点「撤销修改」载入最新设置，再重新编辑。';
const _monitorPending = '正在确认保存结果。';
const _monitorConflict = '请先撤销修改并载入最新设置。';
const _monitorUnconfirmed = '未能确认操作结果，请刷新核对。';
const _monitorHostBusy = '主机正忙，操作没有执行。稍后可以重试。';

final _bar = find.byType(ExecHangarSaveBar);
final _save = find.byKey(const Key('exec-save'));
final _onClose = find.byKey(const Key('exec-on-close'));
final _extend = find.byKey(const Key('exec-extend'));
final _stop = find.byKey(const Key('exec-stop'));

/// The 'exec-on-close' key may sit on the StarBridgeCheckboxTile or, since
/// the UI unify batch, on its inner checkbox; read the tile either way.
bool? _onCloseValue(WidgetTester tester) {
  final keyed = tester.widget(_onClose);
  if (keyed is StarBridgeCheckboxTile) return keyed.value;
  return tester
      .widget<StarBridgeCheckboxTile>(
        find
            .ancestor(
              of: _onClose,
              matching: find.byType(StarBridgeCheckboxTile),
            )
            .first,
      )
      .value;
}

void main() {
  testWidgets('invalid_request confirms matching settings through readback', (
    tester,
  ) async {
    final port = _Port(
      const BridgeRemoteException('execHangar.invalid_request'),
    );
    await _open(tester, port);
    await _submitDraft(tester);
    await tester.pump();
    _expectBarMessage(tester, _checking);
    port.readback.complete(_snapshot(revision: 1, reminders: port.submitted!));
    await tester.pumpAndSettle();

    expect(_bar, findsNothing);
    expect(_onCloseValue(tester), isTrue);
    expect(port.reads, [false, true]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('backpressure leaves Save available without reading back', (
    tester,
  ) async {
    final port = _Port(
      const BridgeRemoteException('bridge.backpressure', retryable: true),
    );
    await _open(tester, port);
    await _submitDraft(tester);
    await tester.pumpAndSettle();

    _expectBarMessage(tester, _hostBusy);
    expect(find.text(_readError), findsNothing);
    expect(port.reads, [false]);
    expect(_onCloseValue(tester), isTrue);
    expect(_saveEnabled(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Host conflict reads the latest revision and blocks Save', (
    tester,
  ) async {
    final port = _Port(const BridgeRemoteException('execHangar.conflict'));
    await _open(tester, port);
    await _submitDraft(tester);
    await tester.pump();
    port.readback.complete(_snapshot(revision: 2));
    await tester.pumpAndSettle();

    _expectBarMessage(tester, _conflict);
    expect(_saveEnabled(tester), isFalse);
    expect(find.text(_readError), findsNothing);
    expect(port.reads, [false, true]);
    await tester.pumpWidget(const SizedBox());
  });

  for (final result in [
    (name: 'matches the draft', matches: true, revision: 1),
    (name: 'has a conflicting revision', matches: false, revision: 2),
  ]) {
    testWidgets('timeout readback ${result.name}', (tester) async {
      final port = _Port(const BridgeTimeoutException('execHangar.save'));
      await _open(tester, port);
      await _submitDraft(tester);
      await tester.pump();

      _expectBarMessage(tester, _checking);
      expect(_saveEnabled(tester), isFalse);
      expect(find.text(_readError), findsNothing);
      expect(port.reads, [false, true]);

      port.readback.complete(
        _snapshot(
          revision: result.revision,
          reminders: result.matches
              ? port.submitted!
              : const ExecHangarReminders(),
        ),
      );
      await tester.pumpAndSettle();
      expect(port.saves, 1);
      expect(_onCloseValue(tester), isTrue);
      expect(find.text(_readError), findsNothing);

      if (result.matches) {
        expect(_bar, findsNothing);
      } else {
        _expectBarMessage(tester, _conflict);
        expect(_saveEnabled(tester), isFalse);
        await tester.tap(
          find.descendant(of: _bar, matching: find.text('撤销修改')),
        );
        await tester.pumpAndSettle();
        expect(_bar, findsNothing);
        expect(_onCloseValue(tester), isFalse);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('timeout with unchanged revision and content unlocks the draft', (
    tester,
  ) async {
    final port = _Port(const BridgeTimeoutException('execHangar.save'))
      ..initial = _snapshot(revision: 7);
    await _open(tester, port);
    await _submitDraft(tester);
    await tester.pump();
    port.readback.complete(_snapshot(revision: 7));
    await tester.pumpAndSettle();

    _expectBarMessage(tester, _notSaved);
    expect(_saveEnabled(tester), isTrue);
    expect(_onCloseValue(tester), isTrue);
    expect(port.saveRevisions, [7]);
    expect(port.saves, 1);
    await tester.ensureVisible(_onClose);
    await tester.tap(_onClose);
    await tester.pumpAndSettle();
    expect(_onCloseValue(tester), isFalse);

    // A successful read settled this attempt; a later revision is still a
    // regular draft conflict, rather than a pending save confirmation.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('user can save again after failed readback without refreshing', (
    tester,
  ) async {
    final port = _Port(const BridgeTimeoutException('execHangar.save'));
    await _open(tester, port);
    await _submitDraft(tester);
    await tester.pump();
    port.readback.completeError(const BridgeDisconnectedException());
    await tester.pumpAndSettle();
    expect(port.saves, 1);
    expect(_saveEnabled(tester), isTrue);

    port.readback = Completer<ExecHangarSnapshot>();
    await tester.tap(_save);
    await tester.pump();
    expect(port.saveRevisions, [0, 0]);
    expect(port.reads, [false, true, true]);
    _expectBarMessage(tester, _checking);
    port.readback.complete(_snapshot(reminders: port.submitted!));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(port.saves, 2);
    await tester.pumpWidget(const SizedBox());
  });

  for (final matches in [true, false]) {
    for (final editMinutes in [true, false]) {
      testWidgets(
        'editing after failed readback (match: $matches, minutes: $editMinutes)',
        (tester) async {
          final port = _Port(const BridgeTimeoutException('execHangar.save'))
            ..initial = _snapshot(revision: 7);
          await _open(tester, port);
          await _submitDraft(tester);
          await tester.pump();
          port.readback.completeError(const BridgeDisconnectedException());
          await tester.pumpAndSettle();
          final submitted = port.submitted!;

          if (editMinutes) {
            await pickExecPreset(tester, execBeforeOpen, 10);
          } else {
            await tester.ensureVisible(_onClose);
            await tester.tap(_onClose);
          }
          await tester.pumpAndSettle();
          await _refresh(
            tester,
            port,
            _snapshot(
              revision: 8,
              reminders: matches ? submitted : const ExecHangarReminders(),
            ),
          );
          expect(_onCloseValue(tester), editMinutes);
          expect(_bar, findsOneWidget);
          expect(_saveEnabled(tester), matches);
          expect(port.saves, 1);
          if (matches) {
            port.readback = Completer<ExecHangarSnapshot>();
            await tester.tap(_save);
            await tester.pump();
            expect(port.saveRevisions, [7, 8]);
            expect(port.submitted!.onClose, editMinutes);
            expect(port.submitted!.beforeOpenMinutes, editMinutes ? 10 : 5);
            port.readback.complete(
              _snapshot(revision: 9, reminders: port.submitted!),
            );
            await tester.pumpAndSettle();
            expect(_bar, findsNothing);
          } else {
            _expectBarMessage(tester, _conflict);
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'timeout and failed readback unlock; refresh settles the result',
    (tester) async {
      final port = _Port(const BridgeTimeoutException('execHangar.save'))
        ..initial = _monitoringSnapshot(revision: 7);
      await _open(tester, port);
      await _submitDraft(tester);
      await tester.pump();
      port.readback.completeError(const BridgeDisconnectedException());
      await tester.pumpAndSettle();

      _expectBarMessage(tester, _unconfirmed);
      expect(_saveEnabled(tester), isTrue);
      expect(_actionEnabled(tester, _extend), isFalse);
      expect(_onCloseValue(tester), isTrue);
      expect(port.saves, 1);

      await _refresh(tester, port, _monitoringSnapshot(revision: 7));
      _expectBarMessage(tester, _notSaved);
      expect(find.text(_unconfirmed), findsNothing);
      expect(_saveEnabled(tester), isTrue);
      expect(_actionEnabled(tester, _extend), isTrue);
      expect(port.reads, [false, true, true]);
      expect(port.saves, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en'),
  ]) {
    testWidgets('pending save blocks implicit saves in $locale', (
      tester,
    ) async {
      final port = _Port(const BridgeTimeoutException('execHangar.save'))
        ..initial = _monitoringSnapshot(revision: 7);
      await _open(tester, port, locale: locale);
      await _submitDraft(tester);
      await tester.pump();
      port.readback.completeError(const BridgeDisconnectedException());
      await tester.pumpAndSettle();
      expect(_saveEnabled(tester), isTrue);
      expect(_actionEnabled(tester, _extend), isFalse);
      await tester.ensureVisible(_extend);
      await tester.tap(_extend);
      await tester.pumpAndSettle();
      final panel = tester.widget<ExecHangarMonitorPanel>(
        find.byType(ExecHangarMonitorPanel),
      );
      expect(panel.saveUnconfirmed, isTrue);
      // Also guard callbacks already captured before the panel was rebuilt.
      for (final action in ExecHangarAction.values.where(
        (a) => a != ExecHangarAction.stop,
      )) {
        panel.onCommand(action, 60, false);
      }
      await tester.pumpAndSettle();
      expect(port.saveRevisions, [7]);
      expect(port.monitors, isEmpty);
      final context = tester.element(find.byType(ExecHangarMonitorPanel));
      expect(
        find.text(AppStrings.of(context).text('execHangar.saveUnconfirmed')),
        findsWidgets,
      );
      // Editing must leave the unresolved attempt guarded.
      await tester.ensureVisible(_onClose);
      await tester.tap(_onClose);
      await tester.pumpAndSettle();
      expect(_onCloseValue(tester), isFalse);
      expect(_saveEnabled(tester), isTrue);
      expect(_actionEnabled(tester, _extend), isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final matchesDraft in [true, false]) {
    testWidgets(
      'successful stop resolves pending save (matches: $matchesDraft)',
      (tester) async {
        final port = _Port(const BridgeTimeoutException('execHangar.save'))
          ..initial = _monitoringSnapshot(revision: 7)
          ..monitorResult = _snapshot(
            revision: 8,
            reminders: ExecHangarReminders(
              beforeChange: !matchesDraft,
              beforeClose: true,
              onClose: matchesDraft,
            ),
          );
        await _open(tester, port);
        await _submitDraft(tester);
        await tester.pump();
        port.readback.completeError(const BridgeDisconnectedException());
        await tester.pumpAndSettle();
        _expectBarMessage(tester, _unconfirmed);
        expect(_saveEnabled(tester), isTrue);

        await tester.ensureVisible(_stop);
        await tester.tap(_stop);
        await tester.pumpAndSettle();

        expect(port.monitors, [(ExecHangarAction.stop, 7)]);
        expect(port.reads, [false, true]);
        expect(_onCloseValue(tester), isTrue);
        if (matchesDraft) {
          expect(_bar, findsNothing);
        } else {
          _expectBarMessage(tester, _notSaved);
          expect(_saveEnabled(tester), isTrue);
          await _refresh(tester, port, port.monitorResult!);
          _expectBarMessage(tester, _notSaved);
          expect(_saveEnabled(tester), isTrue);
          port.readback = Completer<ExecHangarSnapshot>();
          await tester.tap(_save);
          await tester.pump();
          expect(port.saveRevisions, [7, 8]);
          port.readback.complete(
            _snapshot(revision: 9, reminders: port.submitted!),
          );
          await tester.pumpAndSettle();
          expect(_bar, findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'unconfirmed stop reads back the new state and confirms the draft',
    (tester) async {
      final port = _Port(const BridgeTimeoutException('execHangar.save'))
        ..initial = _monitoringSnapshot(revision: 7)
        ..monitorError = const BridgeRemoteException(
          'execHangar.committed_unconfirmed',
        );
      await _open(tester, port);
      await _submitDraft(tester);
      await tester.pump();
      port.readback.completeError(const BridgeDisconnectedException());
      await tester.pumpAndSettle();
      _expectBarMessage(tester, _unconfirmed);

      port.readback = Completer<ExecHangarSnapshot>();
      await tester.ensureVisible(_stop);
      await tester.tap(_stop);
      await tester.pump();
      expect(port.reads, [false, true, true]);
      port.readback.complete(
        _snapshot(
          revision: 8,
          reminders: const ExecHangarReminders(
            beforeChange: false,
            beforeClose: true,
            onClose: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(port.monitors, [(ExecHangarAction.stop, 7)]);
      expect(port.reads, [false, true, true]);
      expect(_stop, findsNothing);
      expect(_bar, findsNothing);
      expect(find.text(_monitorUnconfirmed), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('unconfirmed stop shows a refresh prompt if readback fails', (
    tester,
  ) async {
    final port = _Port(const BridgeTimeoutException('execHangar.save'))
      ..initial = _monitoringSnapshot(revision: 7)
      ..monitorError = const BridgeRemoteException(
        'execHangar.committed_unconfirmed',
      );
    await _open(tester, port);
    await tester.ensureVisible(_stop);
    await tester.tap(_stop);
    await tester.pump();
    expect(port.reads, [false, true]);
    port.readback.completeError(
      const BridgeRemoteException('bridge.backpressure'),
    );
    await tester.pumpAndSettle();

    expect(port.monitors, [(ExecHangarAction.stop, 7)]);
    expect(port.reads, [false, true]);
    expect(_stop, findsOneWidget);
    expect(find.text(_monitorUnconfirmed), findsOneWidget);
    expect(find.text(_monitorHostBusy), findsNothing);
    expect(find.text(_readError), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final scenario in [
    (
      name: 'local generation change',
      error: const BridgeStaleGenerationException(3, 4),
      readbackFails: false,
    ),
    (
      name: 'remote stale generation',
      error: const BridgeRemoteException('execHangar.stale_generation'),
      readbackFails: false,
    ),
    (
      name: 'timeout',
      error: const BridgeTimeoutException('execHangar.stop'),
      readbackFails: false,
    ),
    (
      name: 'timeout and readback failure',
      error: const BridgeTimeoutException('execHangar.stop'),
      readbackFails: true,
    ),
  ]) {
    testWidgets('stop after ${scenario.name} reads back without replay', (
      tester,
    ) async {
      final port = _Port(const BridgeTimeoutException('execHangar.save'))
        ..initial = _monitoringSnapshot(revision: 7)
        ..monitorError = scenario.error;
      await _open(tester, port);
      await tester.ensureVisible(_stop);
      await tester.tap(_stop);
      await tester.pump();
      expect(port.reads, [false, true]);
      if (scenario.readbackFails) {
        port.readback.completeError(const BridgeDisconnectedException());
      } else {
        port.readback.complete(_snapshot(revision: 8));
      }
      await tester.pumpAndSettle();

      expect(port.monitors, [(ExecHangarAction.stop, 7)]);
      expect(port.reads, [false, true]);
      final feedback = scenario.readbackFails ? findsOneWidget : findsNothing;
      expect(_stop, feedback);
      expect(find.text(_monitorUnconfirmed), feedback);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('stop backpressure says it did not run and allows retry', (
    tester,
  ) async {
    final port = _Port(const BridgeTimeoutException('execHangar.save'))
      ..initial = _monitoringSnapshot(revision: 7)
      ..monitorError = const BridgeRemoteException('bridge.backpressure');
    await _open(tester, port);
    await tester.ensureVisible(_stop);
    await tester.tap(_stop);
    await tester.pumpAndSettle();

    expect(port.monitors, [(ExecHangarAction.stop, 7)]);
    expect(port.reads, [false]);
    expect(find.text(_monitorHostBusy), findsOneWidget);
    expect(find.text(_monitorUnconfirmed), findsNothing);
    expect(tester.widget<OutlinedButton>(_stop).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unchanged readback unlocks extend; later conflict blocks it', (
    tester,
  ) async {
    final port = _Port(const BridgeTimeoutException('execHangar.save'))
      ..initial = _monitoringSnapshot(revision: 7);
    await _open(tester, port);
    expect(_actionEnabled(tester, _extend), isTrue);
    final adjust = find.byKey(const Key('exec-adjust'));
    await tester.ensureVisible(adjust);
    await tester.tap(adjust);
    await tester.pumpAndSettle();
    await _submitDraft(tester);
    await tester.pump();
    port.readback.complete(_monitoringSnapshot(revision: 7));
    await tester.pumpAndSettle();

    _expectBarMessage(tester, _notSaved);
    expect(_saveEnabled(tester), isTrue);
    expect(_actionEnabled(tester, _extend), isTrue);
    expect(find.text(_monitorPending), findsNothing);
    expect(find.text(_monitorConflict), findsNothing);
    expect(port.saves, 1);
    expect(_onCloseValue(tester), isTrue);

    await _refresh(tester, port, _monitoringSnapshot(revision: 8));
    expect(_actionEnabled(tester, _extend), isFalse);
    expect(find.text(_monitorPending), findsNothing);
    expect(find.text(_monitorConflict), findsOneWidget);
    expect(port.monitors, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disconnection keeps the draft if readback also fails', (
    tester,
  ) async {
    final port = _Port(const BridgeDisconnectedException());
    await _open(tester, port);
    await _submitDraft(tester);
    await tester.pump();
    port.readback.completeError(const BridgeDisconnectedException());
    await tester.pumpAndSettle();

    _expectBarMessage(tester, _unconfirmed);
    expect(_saveEnabled(tester), isTrue);
    expect(_onCloseValue(tester), isTrue);
    expect(find.text(_readError), findsNothing);
    expect(port.reads, [false, true]);

    await _refresh(
      tester,
      port,
      _snapshot(revision: 1, reminders: port.submitted!),
    );
    expect(_bar, findsNothing);
    expect(port.reads, [false, true, true]);
    expect(port.saves, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('initial read failure remains at the top of the page', (
    tester,
  ) async {
    final port = _Port(const BridgeTimeoutException('execHangar.save'))
      ..failInitialRead = true;
    await _open(tester, port);

    expect(find.text(_readError).hitTestable(), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text(_readError),
        matching: find.byType(SingleChildScrollView),
      ),
      findsWidgets,
    );
    expect(_bar, findsNothing);
    expect(port.saves, 0);
    await tester.pumpWidget(const SizedBox());
  });
}

bool _saveEnabled(WidgetTester tester) => _actionEnabled(tester, _save);

bool _actionEnabled(WidgetTester tester, Finder control) =>
    tester
        .widget<StarBridgeActionButton>(
          find.ancestor(
            of: control,
            matching: find.byType(StarBridgeActionButton),
          ),
        )
        .onActivate !=
    null;

void _expectBarMessage(WidgetTester tester, String message) {
  final feedback = find.descendant(of: _bar, matching: find.text(message));
  expect(feedback.hitTestable(), findsOneWidget);
  expect(
    find.ancestor(
      of: feedback,
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.liveRegion == true,
      ),
    ),
    findsWidgets,
  );
}

Future<void> _open(
  WidgetTester tester,
  _Port port, {
  Locale locale = const Locale('zh', 'CN'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Scaffold(body: ExecHangarPage(port: port)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _submitDraft(WidgetTester tester) async {
  await tester.ensureVisible(_onClose);
  await tester.tap(_onClose);
  await tester.pumpAndSettle();
  await tester.tap(_save);
}

Future<void> _refresh(
  WidgetTester tester,
  _Port port,
  ExecHangarSnapshot snapshot,
) async {
  port.readback = Completer<ExecHangarSnapshot>()..complete(snapshot);
  final refresh = find.byKey(const Key('exec-refresh'));
  await tester.ensureVisible(refresh);
  await tester.tap(refresh);
  await tester.pumpAndSettle();
}

ExecHangarSnapshot _monitoringSnapshot({required int revision}) {
  final now = DateTime.utc(2026, 10, 9);
  final boundary = now.add(const Duration(hours: 2));
  return _snapshot(
    revision: revision,
    reminders: const ExecHangarReminders(enabled: true),
    plan: ExecHangarPlan(
      active: true,
      state: 'noEvent',
      onlyNext: false,
      endsAt: now.add(const Duration(hours: 1)),
      outside: ExecHangarNotice(boundary, boundary, true),
    ),
  );
}

ExecHangarSnapshot _snapshot({
  int revision = 0,
  ExecHangarReminders reminders = const ExecHangarReminders(),
  ExecHangarPlan? plan,
}) => ExecHangarSnapshot(
  revision: revision,
  reminders: reminders,
  now: DateTime.utc(2026, 10, 9),
  reliable: plan != null,
  refreshFailed: false,
  deliveryState: 'idle',
  phases: const [],
  windows: const [],
  plan: plan,
);

final class _Port implements ExecHangarPort {
  _Port(this.saveError);

  final Exception saveError;
  final reads = <bool>[];
  final saveRevisions = <int>[];
  final monitors = <(ExecHangarAction, int)>[];
  var initial = _snapshot();
  ExecHangarSnapshot? monitorResult;
  Exception? monitorError;
  var readback = Completer<ExecHangarSnapshot>();
  var failInitialRead = false;
  int get saves => saveRevisions.length;
  ExecHangarReminders? submitted;

  @override
  Future<ExecHangarSnapshot> read({bool refresh = false}) async {
    reads.add(refresh);
    if (refresh) return readback.future;
    if (failInitialRead) throw const BridgeDisconnectedException();
    return initial;
  }

  @override
  Future<ExecHangarSnapshot> save(
    ExecHangarReminders reminders,
    int revision,
  ) async {
    saveRevisions.add(revision);
    submitted = reminders;
    throw saveError;
  }

  @override
  Future<ExecHangarSnapshot> monitor(
    ExecHangarAction action,
    int revision, {
    int durationMinutes = 60,
    bool onlyNext = false,
  }) async {
    monitors.add((action, revision));
    if (monitorError case final error?) throw error;
    return monitorResult!;
  }
}
