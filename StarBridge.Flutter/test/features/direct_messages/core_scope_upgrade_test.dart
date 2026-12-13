// Partner chat package C, step 1: when SCM Core owns messages and rooms, an
// older sign-in lacks the new chat scopes. The DM page and the groups/rooms
// page offer the shell's "Update SCM authorization"; the stranger-message
// privacy row says it moved to the SCM website.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_identity_notice.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/settings/direct_message_privacy_setting.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../../_support/official_fleet_motion_helpers.dart' show scopedApp;
import '../friends/social_layout_test.dart' show app, loadFonts, size;
import '../social_spaces/social_spaces_page_test.dart' show SpaceFixture;

const _dir = String.fromEnvironment('STARBRIDGE_TEST_VISUAL_DIR');
const _tag = String.fromEnvironment('SB_SHOT_TAG', defaultValue: 'shot');

final class _RefusingPort
    implements
        DirectMessagesPort,
        DirectMessageDirectoryUpdatesPort,
        DirectMessageTradePort {
  _RefusingPort({required this.coreEnabled});

  @override
  final bool coreEnabled;
  @override
  bool get supportsTradeContext => false;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) => throw StateError('read only');
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async =>
      throw const DirectReadFailure('identity_unavailable');
  @override
  Future<List<Conversation>> receiveDirectory() => directory();
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) =>
      throw const DirectReadFailure('identity_unavailable');
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

AccountProjection _account({required bool missing}) => AccountProjection(
  sessionState: AccountSessionState.signedIn,
  operation: AccountOperation.none,
  generation: 1,
  profileFreshness: AccountProfileFreshness.live,
  identity: const AccountIdentityProjection.unavailable(),
  compatibility: const AccountCompatibilityProjection.unavailable(),
  localeOptions: const [],
  timeZoneOptions: const [],
  missingAuthorizationScopes: missing ? const ['social.chat.read'] : const [],
);

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  if (_dir.isEmpty) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await Directory(_dir).create(recursive: true);
    await File('${dir.path}/$name-$_tag.png')
        .writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(loadFonts);

  Future<DirectMessagesModule> pumpMessages(
    WidgetTester tester, {
    required bool core,
    required bool missing,
    VoidCallback? upgrade,
    GlobalKey? shot,
  }) async {
    size(tester, const Size(760, 420));
    final port = _RefusingPort(coreEnabled: core);
    final module = DirectMessagesModule(port);
    await module.refresh();
    final account = ValueNotifier(_account(missing: missing));
    addTearDown(account.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: AccountPresenceScope(
          account: account,
          connection: null,
          upgradeAuthorization: upgrade,
          child: app(
            Scaffold(
              body: NativeViewportScope(
                active: true,
                child: DirectMessagesPage(
                  createPort: () => port,
                  sharedModule: module,
                  onBack: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(DirectIdentityTiming.grey);
    return module;
  }

  Future<void> close(WidgetTester tester, DirectMessagesModule module) async {
    await tester.pumpWidget(const SizedBox());
    module.dispose();
    await tester.pump();
  }

  testWidgets('Core messages without the chat scope offer the update', (
    tester,
  ) async {
    final shot = GlobalKey();
    var upgrades = 0;
    final module = await pumpMessages(
      tester,
      core: true,
      missing: true,
      upgrade: () => upgrades++,
      shot: shot,
    );
    await _shot(tester, shot, 'dm-core-scope-missing');
    expect(
      find.byKey(const ValueKey('direct-identity-upgrade')),
      findsOneWidget,
    );
    expect(find.text('私信需要更新 SCM 授权后才能收发'), findsOneWidget);
    // Not the "recovering" grey line: the account is fine, the scope is not.
    expect(find.byKey(const ValueKey('direct-identity-grey')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('direct-identity-upgrade-action')),
    );
    expect(upgrades, 1);
    await close(tester, module);
  });

  testWidgets('Relay messages and a complete sign-in keep the old notice', (
    tester,
  ) async {
    for (final (core, missing) in [(false, true), (true, false)]) {
      final module = await pumpMessages(tester, core: core, missing: missing);
      expect(
        find.byKey(const ValueKey('direct-identity-upgrade')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('direct-identity-grey')),
        findsOneWidget,
      );
      await close(tester, module);
    }
  });

  testWidgets('groups and rooms without their scope offer the update', (
    tester,
  ) async {
    final fixture = SpaceFixture(deniedOperation: 'list');
    addTearDown(fixture.close);
    final account = ValueNotifier(_account(missing: true));
    addTearDown(account.dispose);
    var upgrades = 0;
    final shot = GlobalKey();
    size(tester, const Size(1280, 880));
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: AccountPresenceScope(
          account: account,
          connection: null,
          upgradeAuthorization: () => upgrades++,
          child: scopedApp(
            NativeViewportScope(
              active: true,
              child: SocialSpacesPage(session: fixture.session),
            ),
            InteractionSuite.standard,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _shot(tester, shot, 'spaces-scope-missing');
    expect(find.text('群和房间需要更新 SCM 授权后才能使用。'), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('social-spaces-upgrade-authorization')),
    );
    expect(upgrades, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('groups and rooms offer no dead update button', (tester) async {
    // Core refused a scope the account does not list as missing: the shell's
    // update would do nothing, so no button.
    final fixture = SpaceFixture(deniedOperation: 'list');
    addTearDown(fixture.close);
    final account = ValueNotifier(_account(missing: false));
    addTearDown(account.dispose);
    size(tester, const Size(1280, 880));
    await tester.pumpWidget(
      AccountPresenceScope(
        account: account,
        connection: null,
        upgradeAuthorization: () {},
        child: scopedApp(
          NativeViewportScope(
            active: true,
            child: SocialSpacesPage(session: fixture.session),
          ),
          InteractionSuite.standard,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('群和房间需要更新 SCM 授权后才能使用。'), findsOneWidget);
    expect(
      find.byKey(const Key('social-spaces-upgrade-authorization')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('stranger-message privacy says it moved to the SCM website', (
    tester,
  ) async {
    for (final onWeb in [true, false]) {
      final shot = GlobalKey();
      size(tester, const Size(760, 220));
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: app(
            Scaffold(
              body: onWeb
                  ? const DirectMessagePrivacyOnWeb(
                      child: DirectMessagePrivacySetting(),
                    )
                  : const DirectMessagePrivacySetting(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (onWeb) await _shot(tester, shot, 'privacy-stranger-messages');
      expect(
        find.text('陌生人私信设置改在 SCM 网站的「消息」里管理。'),
        onWeb ? findsOneWidget : findsNothing,
      );
      expect(find.text('暂时无法读取私信接收设置。'), onWeb ? findsNothing : findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
