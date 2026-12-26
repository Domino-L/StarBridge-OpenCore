import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_safety.dart';
import 'package:starbridge_flutter/features/account/account_safety_dialog.dart';
import 'package:starbridge_flutter/features/common/friend_command_outcome.dart';
import 'package:starbridge_flutter/features/common/sanction.dart';
import 'package:starbridge_flutter/features/common/sanction_notice.dart';
import 'package:starbridge_flutter/features/communities/community_admissions_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_send_port.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/party_rooms/example_party_rooms_adapter.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_action_dialogs.dart';
import 'package:starbridge_flutter/features/party_rooms/room_feedback.dart';
import 'package:starbridge_flutter/platform/window/menu_action_validation.dart';

import '../../app/menu_overlay/menu_friend_commands_test.dart' as friends;

const permanentCopy = <String, (String, String, String)>{
  'warning': (
    '你已收到永久警告。',
    '你已收到永久警告。',
    'You have received a permanent warning.',
  ),
  'chat_mute': (
    '你已被永久禁言。',
    '你已被永久禁言。',
    'You have been permanently muted in chat.',
  ),
  'profile_restriction': (
    '你的个人资料功能已被永久限制。',
    '你的個人資料功能已被永久限制。',
    'Your access to profile features has been permanently restricted.',
  ),
  'room_creation_restriction': (
    '你的建房权限已被永久限制。',
    '你的建立房間權限已被永久限制。',
    'Your ability to create rooms has been permanently restricted.',
  ),
  'room_participation_restriction': (
    '你的加入房间权限已被永久限制。',
    '你的加入房間權限已被永久限制。',
    'Your ability to join rooms has been permanently restricted.',
  ),
  'fleet_participation_restriction': (
    '你的舰队参与权限已被永久限制。',
    '你的艦隊參與權限已被永久限制。',
    'Your ability to participate in fleets has been permanently restricted.',
  ),
  'ship_media_upload_restriction': (
    '你的舰船图片上传权限已被永久限制。',
    '你的艦船圖片上傳權限已被永久限制。',
    'Your ability to upload ship images has been permanently restricted.',
  ),
  'social_restriction': (
    '你的社交功能已被永久限制。',
    '你的社交功能已被永久限制。',
    'Your access to social features has been permanently restricted.',
  ),
  'account_restriction': (
    '你的账号已被永久限制。',
    '你的帳號已被永久限制。',
    'Your account has been permanently restricted.',
  ),
};

const locales = [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en', 'US')];
const until = '2027-04-18T18:30:00+08:00';

Sanction restriction(String type, {String? date = until}) => Sanction.parse({
  'restrictionType': type,
  'expiresAt': date,
})!;

class _Safety implements AccountSafetyPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get canSubmit => false;
  @override
  Future<AccountSafetySnapshot> read() async =>
      AccountSafetySnapshot([], [], [], DateTime.utc(2026));
  @override
  Future<AccountAppealOutcome> submit(String id, String details, String requestId) =>
      throw StateError('Read only');
  @override
  void dispose() {}
}

Widget reviewApp(Locale locale, Widget body) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: locale,
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(AppearanceMode.dark), locale),
  builder: (_, child) => SanctionActions(
    open: (context) => showAccountSafetyDialog(context, _Safety()),
    child: child!,
  ),
  home: Scaffold(body: body),
);

void main() {
  test('Only rejected commands with an explicit valid expiry qualify', () {
    for (final value in [
      null, {}, {'restrictionType': 'warning'},
      {'restrictionType': 'Warning', 'expiresAt': null},
      for (final bad in [false, 0, 'bad', '2027-02-30T11:00:00Z', '2027-01-01T11:00:00'])
        {'restrictionType': 'warning', 'expiresAt': bad},
    ]) {
      expect(Sanction.fromResult({'status': 'rejected', 'sanction': value}), isNull);
    }
    for (final status in ['accepted', 'unknown']) {
      expect(Sanction.fromResult({
        'status': status, 'sanction': restriction('warning').toWire(),
      }), isNull);
    }
    expect(restriction('warning').expiresAt, DateTime.utc(2027, 4, 18, 10, 30));
  });

  test('Chat and admission receipts retain the validated fields', () {
    final intent = CommunityChatSendIntent(
      targetRef: 'a' * 32, requestId: 'b' * 32, text: 'Test',
    );
    for (final restricted in [true, false]) {
      final result = <String, Object?>{
        'schemaVersion': 1, 'targetRef': intent.targetRef, 'requestId': intent.requestId,
        'status': 'rejected', 'error': 'notAllowed',
        if (restricted) 'sanction': restriction('account_restriction', date: null).toWire(),
      };
      final chat = CommunityChatSendOutcome.parse(result, intent);
      final admission = CommunityAdmissionOutcome.parse(result);
      expect(chat.error, 'notAllowed');
      expect(admission.error, 'notAllowed');
      expect(chat.sanction?.type, restricted ? 'account_restriction' : null);
      expect(admission.sanction?.type, chat.sanction?.type);
    }
  });

  test('Appeal intent is local to the active window and carries no arguments', () {
    final action = {'opening': 8, 'action': 'accountSafety', 'key': '', 'value': ''};
    expect(validMenuFriendsAction(action, 8), isTrue);
    expect(validMenuFriendsAction(action, 9), isFalse);
    expect(validMenuFriendsAction({...action, 'value': '/redirect'}, 8), isFalse);
    expect(validMenuFriendsAction({...action, 'key': 'target'}, 8), isFalse);
  });

  test('Friends overlay retains only validated details on a rejection', () {
    for (final feedback in ['rejected', 'unknown']) {
      final view = MenuFriendsView.parse(jsonEncode({
        'state': 'unavailable', 'interactive': true, 'section': 'friends',
        'query': '', 'busy': false, 'requiresRefresh': true, 'actions': {},
        'feedback': feedback, 'sanction': restriction('social_restriction').toWire(),
      }));
      expect(view.feedback, feedback);
      expect(view.sanction?.type, feedback == 'rejected' ? 'social_restriction' : null);
    }
  });

  testWidgets('appeal stays below the message at narrow and wide widths', (tester) async {
    for (final width in [280.0, 780.0]) {
      for (final date in [null, until]) {
        await tester.pumpWidget(reviewApp(locales.first, Center(
          child: SizedBox(
            width: width,
            child: SanctionNotice(restriction('chat_mute', date: date)),
          ),
        )));
        await tester.pumpAndSettle();
        final text = find.textContaining('禁言');
        final appeal = find.byKey(const Key('sanction-appeal'));
        expect(tester.getTopLeft(appeal).dy, greaterThanOrEqualTo(tester.getBottomLeft(text).dy));
      }
    }
  });

  testWidgets('floating room title stays inside the scroll viewport', (tester) async {
    final module = PartyRoomsModule(ExamplePartyRoomsAdapter());
    addTearDown(module.dispose);
    await module.refresh();
    await tester.pumpWidget(reviewApp(locales.first, const SizedBox.shrink()));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold));
    unawaited(createRoomDialog(context, module));
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('room-create-title'));
    await tester.enterText(field, '远航探索队');
    await tester.pumpAndSettle();
    final position = Scrollable.of(tester.element(field)).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    if (!context.mounted) throw StateError('Missing room host');
    final viewport = find.ancestor(of: field, matching: find.byType(SingleChildScrollView)).first;
    final label = find.descendant(of: field, matching: find.text(roomActionText(context, 'title')));
    expect(tester.getTopLeft(label).dy, greaterThanOrEqualTo(tester.getTopLeft(viewport).dy));
  });

  for (final outcome in ['sanction', 'rejected', 'unknown']) {
    testWidgets('compact friends $outcome shows appropriate hints and refreshes after back', (tester) async {
      final port = friends.CommandPort();
      final views = <Map<String, Object?>>[];
      final session = MenuFriendsSession(port, views.add)..show(true);
      addTearDown(session.dispose);
      MenuFriendsView current() => MenuFriendsView.parse(jsonEncode(views.last));
      Future<void> render() async {
        await tester.pumpWidget(reviewApp(locales.first, SizedBox(
          width: 450,
          child: MenuFriendsPanel(
            embedded: true,
            inWindow: true,
            view: current(),
            onClose: () {},
            onAction: session.act,
          ),
        )));
        await tester.pumpAndSettle();
      }

      friends.answer(port, friends.directory('friend'));
      await tester.pump();
      session.act('search', '', 'Fixture');
      friends.answer(port, friends.directory('none', query: 'Fixture'));
      await tester.pump();
      session.act('run', current().rows.single.key!, 'send');
      final restricted = outcome == 'sanction';
      port.writes.single.result.complete(FriendCommandResult(
        restricted ? 'rejected' : outcome,
        error: 'forbidden',
        sanction: restricted ? restriction('social_restriction') : null,
      ));
      await tester.pump();
      await render();
      final refresh = find.byKey(const ValueKey('friends-refresh-'));
      void checkPending() {
        expect(current().requiresRefresh, isTrue);
        expect(refresh.hitTestable(), findsOneWidget);
        expect(find.byType(SanctionNotice), restricted ? findsOneWidget : findsNothing);
        for (final text in ['核对列表前暂不可继续好友操作。', '请刷新列表核对当前关系。']) {
          expect(find.text(text, skipOffstage: false), restricted ? findsNothing : findsOneWidget);
        }
      }
      checkPending();
      await tester.tap(find.byKey(const ValueKey('friends-section-friends')));
      await render();
      expect(current().section, 'friends');
      checkPending();
      final reads = port.reads.length;
      await tester.tap(refresh);
      expect(port.reads, hasLength(reads + 1));
      friends.answer(port, friends.directory('friend'));
      await tester.pump();
      await render();
      expect(current().requiresRefresh, isFalse);
      expect(current().state, 'ready');
      expect(current().rows.single.name, 'Fixture');
      expect(find.byKey(ValueKey('friend-row-${current().rows.single.key}')), findsOneWidget);
      expect(refresh, findsNothing);
      expect(find.byType(SanctionNotice), findsNothing);
      session.dispose();
      await tester.pump();
    });
  }

  for (final (index, locale) in locales.indexed) {
    testWidgets('$locale nine types, local time, permanent and appeal', (tester) async {
      final permanent = restriction('account_restriction', date: null);
      await tester.pumpWidget(reviewApp(locale, Center(child: SanctionNotice(permanent))));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(SanctionNotice));
      final material = MaterialLocalizations.of(context);
      final local = DateTime.parse(until).toLocal();
      expect(Sanction.labels, hasLength(9));
      for (final entry in Sanction.labels.entries) {
        final labels = entry.value;
        final copy = permanentCopy[entry.key]!;
        expect(
          sanctionMessage(context, restriction(entry.key, date: null)),
          [copy.$1, copy.$2, copy.$3][index],
        );
        final name = [labels.$1, labels.$2, labels.$3][index];
        final text = sanctionMessage(context, restriction(entry.key));
        expect(text, contains(name));
        expect(text, contains(material.formatShortDate(local)));
        expect(text, contains(material.formatTimeOfDay(
          TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: index != 2,
        )));
        if (index != 2) expect(text, isNot(matches(RegExp('[a-zA-Z]'))));
      }
      expect(find.text([
        '你的账号已被永久限制。', '你的帳號已被永久限制。',
        'Your account has been permanently restricted.',
      ][index]), findsOneWidget);
      final label = ['账号状态与申诉', '帳號狀態與申訴', 'Account status and appeals'][index];
      final button = tester.widget<StarBridgeActionButton>(find.byType(StarBridgeActionButton));
      expect(button.kind, StarBridgeActionKind.secondary);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account-safety-dialog')), findsOneWidget);
    });

    testWidgets('$locale missing expiry retains 0.7.5 wording', (tester) async {
      final missing = Sanction.fromResult({
        'status': 'rejected', 'sanction': {'restrictionType': 'warning'},
      });
      await tester.pumpWidget(reviewApp(locale, RoomFeedback('forbidden', sanction: missing)));
      await tester.pumpAndSettle();
      expect(find.text([
        '当前账号无权执行此操作。', '目前帳號無權執行此操作。',
        'This account cannot perform this action.',
      ][index]), findsOneWidget);
      showFriendCommandOutcome(
        tester.element(find.byType(RoomFeedback)),
        FriendCommandResult('rejected', error: 'forbidden', sanction: missing), 'send',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text([
        '当前账号无权读取这些好友信息。', '目前帳號無權讀取這些好友資訊。',
        'This account does not have permission to read these friends.',
      ][index]), findsOneWidget);
      expect(find.byType(SanctionNotice), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
