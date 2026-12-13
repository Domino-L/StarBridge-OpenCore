import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/contract_collaboration_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_schema.dart';
import 'package:starbridge_flutter/features/game_log/contract_records.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_compact_select.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';

Map<String, Object?> _record(String kind, String reference) => {
  'reference': reference,
  'category': 'contractCollaboration',
  'source': 'local',
  'priority': 'normal',
  'title': '',
  'body': '',
  'createdAt': '2026-11-23T10:00:00Z',
  'read': true,
  'actionTarget': '',
  'actionLabel': '',
  'isAvailable': false,
  'contractKind': kind,
  'contractCount': kind == 'ContractShareAccepted' ? 1 : 2,
  'displayName': '一名队友',
};

void main() {
  test(
    'notification window ignores malformed legacy contract rows before parsing',
    () async {
      final controller = WindowInboxController(
        (_, _) async => {
          'ready': true,
          'items': [
            {'category': 'contractCollaboration'},
            {
              ..._record('unused', 'd' * 32),
              'category': 'system',
              'title': 'System fixture',
            },
          ],
        },
      );
      addTearDown(controller.dispose);
      expect(await controller.refresh(), isTrue);
      expect(controller.error, isNull);
      expect(controller.items.map((row) => row.title), ['System fixture']);
      expect(controller.skippedItems, 0);
    },
  );
  test('contracts use their own flag with a label and description', () {
    expect(overlayEventTypes.map((e) => e.$1), hasLength(9));
    expect(overlayEventTypes.where((e) => e.$1 == 2048), hasLength(1));
    expect(overlayContractEventOptions, hasLength(7));
    expect(overlayContractEventDefault, 1 | 2 | 4);
    for (final (locale, label) in [
      (const Locale('zh', 'CN'), '合约'),
      (const Locale('zh', 'TW'), '合約'),
      (const Locale('en', 'US'), 'Contracts'),
    ]) {
      final strings = AppStrings.resolve(locale);
      expect(strings.text('overlay.workspace.event.2048'), label);
      expect(
        strings.text('overlay.workspace.event.2048.description'),
        isNot('overlay.workspace.event.2048.description'),
      );
    }
  });

  // D650: timing validation belongs to log recognition, not inbox receipts.
  test('log records validate timing and record claims', () {
    final payload = _record('ContractCompleted', 'c' * 32)
      ..['contractCount'] = 1
      ..['contractTitle'] = '护航'
      ..['elapsedSeconds'] = 760
      ..['joined'] = true
      ..['previousSeconds'] = 902;
    payload['kind'] = payload.remove('contractKind');
    payload['count'] = payload.remove('contractCount');
    final contract = ContractLogRecord.parse(payload);
    expect(contract.elapsedSeconds, 760);
    expect(contract.previousSeconds, 902);
    expect(contract.joined, true);
    expect(
      contractCollaborationCopy(
        AppStrings.resolve(const Locale('zh', 'CN')),
        kind: contract.kind,
        count: contract.count,
        contract: contract.contractTitle,
        displayName: contract.displayName,
        elapsedSeconds: contract.elapsedSeconds,
        joined: contract.joined,
        previousSeconds: contract.previousSeconds,
      ),
      ('完成《护航》· 新纪录', '用时 12 分 40 秒（从你加入算，原最快 15 分 02 秒）'),
    );
    payload['previousSeconds'] = 760;
    expect(() => ContractLogRecord.parse(payload), throwsFormatException);
    payload['previousSeconds'] = null;
    payload['elapsedSeconds'] = 43201;
    expect(() => ContractLogRecord.parse(payload), throwsFormatException);
  });

  for (final (locale, accepted, left) in [
    (const Locale('zh', 'CN'), '接受了你共享的合约 · 一份合约', '离开了合约 · 一份合约'),
    (const Locale('zh', 'TW'), '接受了你共享的合約 · 一份合約', '離開了合約 · 一份合約'),
    (
      const Locale('en', 'US'),
      'accepted your shared contract · a contract',
      'left the contract · a contract',
    ),
  ]) {
    testWidgets('inbox excludes contract rows and filter for $locale', (
      tester,
    ) async {
      final c = NotificationInboxController(null)
        ..ready = true
        ..items = [
          InboxItem.parse(_record('ContractShareAccepted', 'a' * 32)),
          InboxItem.parse(_record('ContractShareLeft', 'b' * 32)),
          InboxItem.parse({
            ..._record('unused', 'd' * 32),
            'category': 'system',
            'title': 'System fixture',
          }),
        ];
      addTearDown(c.dispose);
      final tokens = StyleRegistry()
          .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
          .tokens;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildStarBridgeTheme(tokens, locale),
          home: Scaffold(body: NotificationInboxPage(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      // These used to render as notifications; D650 moves them to log records.
      expect(find.text(accepted), findsNothing);
      expect(find.text(left), findsNothing);
      expect(
        find.text(
          AppStrings.resolve(locale).text('contractCollaboration.category'),
        ),
        findsNothing,
      );
      expect(c.items.map((row) => row.title), ['System fixture']);
      expect(find.text('System fixture'), findsOneWidget);
      final filter = tester.widget<StarBridgeCompactSelect<String>>(
        find.byType(StarBridgeCompactSelect<String>),
      );
      expect(
        filter.options.map((option) => option.value),
        contains('cat:system'),
      );
      expect(
        filter.options.map((option) => option.value),
        isNot(contains('cat:contractCollaboration')),
      );
    });
  }
}
