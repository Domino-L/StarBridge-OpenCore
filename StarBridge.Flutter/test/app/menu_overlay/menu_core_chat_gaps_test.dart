// Partner chat package C2: in the in-game menu, SCM Core order cards show the
// order summary, and the rooms tool says rooms moved to the main window
// instead of waiting forever.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_attachment.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_core_rooms_notice.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_text.dart';
import 'package:starbridge_flutter/features/communities/community_invitation_attachment.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

DirectMessage _message(String? attachment, {DirectOrderContext? order}) =>
    DirectMessage(
      1,
      'm1',
      true,
      '',
      DateTime.utc(2026, 11, 28),
      attachment,
      tradeContext: order,
    );

void main() {
  final zh = AppStrings.resolve(const Locale('zh', 'CN'));
  String resolved(Object value) => resolveMenuOverlayValue(value, zh) as String;

  test('order cards show the order summary or say it is not visible', () {
    expect(
      resolved(
        menuCommsAttachmentDetail(
          _message(
            'trade_order',
            order: const DirectOrderContext('A1', '宙斯 MkII'),
          ),
        ),
      ),
      '宙斯 MkII · #A1',
    );
    expect(
      resolved(menuCommsAttachmentDetail(_message('trade_unavailable'))),
      '订单信息不可见',
    );
    expect(
      resolved(menuCommsAttachmentDetail(_message('trade_order'))),
      '订单信息不可见',
    );
    expect(menuCommsAttachmentDetail(_message('image')), '');
    expect(menuCommsAttachmentDetail(_message(null)), '');
  });

  test('community invitations keep their title and summary', () {
    const invitation = CommunityInvitationAttachment(
      title: '北辰',
      summary: '欢迎加入',
      inviteCode: 'secret-code',
    );
    final detail = menuCommsAttachmentDetail(
      DirectMessage(
        1,
        'm1',
        true,
        '',
        DateTime.utc(2026, 11, 28),
        'community_invitation',
        communityInvitation: invitation,
      ),
    );
    expect(detail, '北辰\n欢迎加入');
    expect('$detail', isNot(contains('secret-code')));
  });

  testWidgets('the Core rooms notice parses and shows where rooms went', (
    tester,
  ) async {
    final session = MenuCoreRoomsNotice((_) {});
    final wire = resolveMenuOverlayValue(
      await session.read(),
      zh,
    ) as Map<String, Object?>;
    final view = MenuFeatureView.parse(wire);
    expect(isMenuCoreRoomsNotice(view), isTrue);
    expect(
      isMenuCoreRoomsNotice(const MenuFeatureView('unavailable')),
      isFalse,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MenuCoreRoomsNoticePanel(view: view)),
      ),
    );
    expect(find.text('群和房间已移到客户端主窗口的「房间」页，请在那里使用。'), findsOneWidget);
    await session.closePort();
  });
}
