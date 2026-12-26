import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/presence/manual_presence_widgets.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_menu.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_controller.dart';
import 'package:starbridge_flutter/features/settings/application_support_module.dart';
import 'package:starbridge_flutter/features/settings/diagnostics_settings_page.dart';
import 'package:starbridge_flutter/features/settings/host_unavailable_application_support.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';

import '../../features/onboarding/connection_mode_test.dart' show ModePort, modeFact;
import '../../features/settings/event_log_0742_fixtures.dart';

Widget app(Widget child) {
  const locale = Locale('zh', 'CN');
  return MaterialApp(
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
    home: Scaffold(body: Center(child: child)),
  );
}

ManualPresenceSnapshot _snapshot({
  bool hint = false,
  bool live = false,
  String automatic = 'presence.online',
}) => ManualPresenceSnapshot(
  scope: 1,
  confirmedMode: PresenceVisibility.online,
  canChange: true,
  automaticKey: automatic,
  hasRealtimeAuthority: live,
  realtimeStatus: live ? 1 : null,
  networkTakeover: hint,
);

Widget _menu(ManualPresenceController control) => AccountMenu(
  destinations: const [],
  onIssueAction: () {},
  projection: const ShellChromeProjection(
    overlay: OverlaySceneProjection(
      options: [],
      preferredSceneId: null,
      actualSceneId: null,
      canChange: false,
    ),
    accountLabel: 'Test',
    presenceKey: 'presence.unknown',
    syncKey: 'sync.idle',
    friendAttentionCount: 0,
    notificationCount: 0,
    accountSignedIn: true,
  ),
  expanded: true,
  onSelect: (_) {},
  onLogin: () {},
  onLogout: () {},
  manualPresence: control,
);

void main() {
  late ValueNotifier<ManualPresenceSnapshot> source;
  late ManualPresenceController control;
  setUp(() {
    source = ValueNotifier(_snapshot());
    control = ManualPresenceController(source: source);
    addTearDown(source.dispose);
    addTearDown(control.dispose);
  });

  for (final (locale, expected) in [
    (const Locale('zh', 'CN'), {
      'menu': '连接被加速器或代理接管，可能不稳。可在加速器里把星海舰桥设为不加速。',
      'title': '连接被加速器或代理接管',
      'hint':
          '在线状态可能常变成“连接待确认”。建议在加速器里把星海舰桥设为不加速（直连），或在“设置 › SCM 线路”选择“国内”。',
    }),
    (const Locale('zh', 'TW'), {
      'menu': '連線被加速器或代理接管，可能不穩。可在加速器裡把星海艦橋設為不加速。',
      'title': '連線被加速器或代理接管',
      'hint':
          '線上狀態可能常變成「連線待確認」。建議在加速器裡把星海艦橋設為不加速（直連），或在「設定 › SCM 線路」選擇「國內」。',
    }),
    (const Locale('en'), {
      'menu':
          'An accelerator or proxy is carrying your connection, which may be unstable. Set StarBridge to bypass it.',
      'title': 'Connection goes through an accelerator or proxy',
      'hint':
          'Your status may often show Connection unconfirmed. In your accelerator, set StarBridge to bypass (direct), or select Mainland China under Settings › SCM route.',
    }),
  ]) {
    test('D1463 approved copy $locale', () {
      final strings = AppStrings.resolve(locale);
      for (final entry in expected.entries) {
        expect(strings.text('networkTakeover.${entry.key}'), entry.value);
      }
    });
  }

  testWidgets('D1463 open menu follows takeover changes', (tester) async {
    await tester.pumpWidget(app(_menu(control)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-identity-command')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileCardHeader), findsOneWidget);
    final hint = find.byKey(const Key('account-connection-hint'));
    expect(hint, findsNothing);
    source.value = _snapshot(hint: true);
    await tester.pumpAndSettle();
    expect(hint, findsOneWidget);
    source.value = _snapshot();
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
  });

  testWidgets('D1463 diagnostics follows hint and opens SCM route', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final support = createApplicationSupportModule(HostUnavailableApplicationSupport());
    addTearDown(support.dispose);
    await tester.pumpWidget(app(SettingsPage(
      initialSection: SettingsSection.diagnostics,
      accountAndIdentityBuilder: (_) => const SizedBox(),
      syncPrivacyBuilder: (_) => const SizedBox(),
      notificationsBuilder: (_) => const SizedBox(),
      generalDataBuilder: (_) => const SettingsRow(
        id: 'settings-scm-route-mode',
        title: 'SCM route target',
      ),
      diagnosticsBuilder: (context) => DiagnosticsSettingsPage(
        support: support,
        historyPort: EventSamplePort(total: 12),
        contractRecordsPort: ContractSamplePort(),
        manualPresence: control,
        openScmRoute: SettingsPage.scmRouteAction(context),
      ),
    )));
    final row = find.byKey(const Key('diagnostics-network-takeover'));
    for (final visible in [false, true, false, true]) {
      source.value = _snapshot(hint: visible);
      await tester.pumpAndSettle();
      expect(row, visible ? findsOneWidget : findsNothing);
    }
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('SCM route target'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('route change waits for the new ACK before clearing unconfirmed', (tester) async {
    source.value = _snapshot(hint: true);
    await tester.pumpWidget(app(_menu(control)));
    await tester.pumpAndSettle();
    final label = find.byKey(const Key('manual-presence-self'));
    expect(tester.widget<Text>(label).data, '连接待确认');
    source.value = _snapshot();
    await tester.pump();
    expect(tester.widget<Text>(label).data, '连接待确认');
    source.value = _snapshot(live: true);
    await tester.pump();
    expect(tester.widget<Text>(label).data,
        AppStrings.of(tester.element(label)).text('presence.online'));
  });

  testWidgets('D1464 authority loss updates badge and header dots', (tester) async {
    source.value = _snapshot(live: true);
    await tester.pumpWidget(app(_menu(control)));
    await tester.pumpAndSettle();
    final label = find.byKey(const Key('manual-presence-self'));
    expect(label, findsOneWidget);
    final colors = tester.element(label).tokens.colors;
    final strings = AppStrings.of(tester.element(label));
    for (final key in ['presence.online', 'presence.inGame', 'presence.away']) {
      source.value = _snapshot(live: true, automatic: key);
      await tester.pump();
      expect(tester.widget<Text>(label).data, strings.text(key));
      source.value = _snapshot(automatic: key);
      await tester.pump();
      expect(tester.widget<Text>(label).data, '连接待确认');
      final dot = tester.widget<Container>(find.descendant(
        of: find.byType(ManualPresenceBadge),
        matching: find.byType(Container),
      ));
      expect((dot.decoration! as BoxDecoration).color, colors.warning);
      final avatar = tester.widget<Container>(find.byKey(const Key('account-avatar-status')));
      final border = (avatar.decoration! as BoxDecoration).border! as Border;
      expect(border.top.color, colors.warning);
    }
    await tester.tap(find.byKey(const Key('account-identity-command')));
    await tester.pumpAndSettle();
    final header = find.byType(ProfileCardHeader);
    expect(tester.widget<ProfileCardHeader>(header).presenceKey, 'presence.unknown');
    final status = tester.widget<Text>(find.byKey(const Key('profile-card-status')));
    expect(status.style!.color, colors.warning);
    final dots = tester.widgetList<Container>(
      find.descendant(of: header, matching: find.byType(Container)),
    ).map((widget) => widget.decoration).whereType<BoxDecoration>();
    expect(dots.any((d) => d.shape == BoxShape.circle && d.color == colors.warning), isTrue);
  });

  testWidgets('D1464 invisible and manual offline stay unchanged', (tester) async {
    source.value = const ManualPresenceSnapshot(
      scope: 1,
      confirmedMode: PresenceVisibility.invisible,
    );
    expect(ownShownPresenceKey(control), 'presence.invisible');
    final port = ModePort()..current = modeFact('offline');
    final mode = ConnectionModeController(port);
    addTearDown(port.events.close);
    addTearDown(mode.dispose);
    final ready = mode.refresh();
    await tester.pump(const Duration(milliseconds: 1));
    await ready;
    final offline = ManualPresenceController(source: source, connectionMode: mode);
    addTearDown(offline.dispose);
    expect(ownShownPresenceKey(offline), 'presence.manualOffline');
  });
}
