// Preview-only: renders the settings 游戏时长 card in the state from the
// user's 12-10 screenshot (records on, game not running, local detailed
// records switch failed to read, reset available, history imported).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_controller.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_panel.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/features/local_records/local_records_settings.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;
import '../features/gameplay_time/gameplay_time_test.dart' as gameplay;
import 'settings_0742_harness.dart';

final class _Port implements LocalRecordsPort {
  _Port({required this.fail});
  final bool fail;
  final changes = StreamController<void>.broadcast(sync: true);
  @override
  int get generation => 1;
  @override
  Stream<void> get ownerChanges => changes.stream;
  @override
  bool get supported => true;
  @override
  Future<LocalRecordsSettings> settings() async {
    if (fail) throw StateError('preview');
    return const LocalRecordsSettings(
      enabled: true,
      gameplayConsent: true,
      noticePending: false,
    );
  }

  @override
  Future<LocalRecordsSettings> setEnabled(bool enabled) => settings();
  @override
  Future<void> noticeShown(int generation) async {}
  @override
  Future<LocalRecordsSummary> summary({DateTimeRangeSelection? range}) async =>
      const LocalRecordsSummary(LocalRecordsState.empty);
  @override
  Future<LocalRecordsImport> import(LocalRecordsImportAction action) async =>
      const LocalRecordsImport(running: false);
}

const _hour = 3600;

Future<void> _render(
  WidgetTester tester,
  String name, {
  required bool fail,
  String? error,
}) async {
  final harness = gameplay.Harness(resetSupported: true);
  final port = _Port(fail: fail);
  addTearDown(port.changes.close);
  await tester.pump();
  harness.controller.value = GameplayTimeView(
    consent: 'allowed',
    gameState: 'notRunning',
    seconds: 633 * _hour + 7 * 60,
    savedSeconds: 633 * _hour + 7 * 60,
    accountTotalState: 'available',
    accountTotalSeconds: 633 * _hour + 20 * 60,
    historySupported: true,
    historyState: 'imported',
    historicalSeconds: 604 * _hour + 34 * 60,
    error: error,
  );
  await pumpSettingsPreview(
    tester,
    Padding(
      padding: const EdgeInsets.all(24),
      child: SingleChildScrollView(
        child: LocalRecordsEntryScope(
          available: true,
          child: GameplayTimePanel(
            controller: harness.controller,
            localRecordsBuilder: (gameplayEnabled) =>
                LocalRecordsSettingsControl(
                  port: port,
                  gameplayEnabled: gameplayEnabled,
                ),
          ),
        ),
      ),
    ),
    size: const Size(908, 820),
  );
  await tester.pumpAndSettle();
  await captureSettingsPreview(tester, name);
  await tester.pumpWidget(const SizedBox());
  harness.controller.dispose();
  await tester.pump(const Duration(seconds: 6));
}

void main() {
  setUpAll(loadFonts);
  testWidgets('gameplay card 0742: user state (records read failed)', (
    tester,
  ) async {
    await _render(tester, 'gameplay-card-failed.png', fail: true);
  });
  testWidgets('gameplay card 0742: healthy state', (tester) async {
    await _render(tester, 'gameplay-card-ok.png', fail: false);
  });
  testWidgets('gameplay card 0742: gameplay error with retry', (tester) async {
    await _render(
      tester,
      'gameplay-card-error.png',
      fail: false,
      error: 'unavailable',
    );
  });
}
