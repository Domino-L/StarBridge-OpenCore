import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import 'sanction.dart';

class SanctionActions extends InheritedWidget {
  const SanctionActions({required this.open, required super.child, super.key});
  final void Function(BuildContext) open;

  @override
  bool updateShouldNotify(SanctionActions oldWidget) => open != oldWidget.open;
}

const _permanentMessages = <String, (String, String, String)>{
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

String sanctionMessage(BuildContext context, Sanction sanction) {
  final locale = Localizations.localeOf(context);
  final english = locale.languageCode == 'en';
  final traditional = locale.countryCode == 'TW';
  final names = Sanction.labels[sanction.type]!;
  final name = english ? names.$3 : traditional ? names.$2 : names.$1;
  final local = sanction.expiresAt?.toLocal();
  if (local == null) {
    final message = _permanentMessages[sanction.type]!;
    return english ? message.$3 : traditional ? message.$2 : message.$1;
  }
  final material = MaterialLocalizations.of(context);
  final date = material.formatShortDate(local);
  final time = material.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: !english || MediaQuery.alwaysUse24HourFormatOf(context),
  );
  if (english) return 'Your access is restricted until $date $time because of $name.';
  return '你因$name被限制到 $date $time。';
}

class SanctionNotice extends StatelessWidget {
  const SanctionNotice(this.sanction, {this.onOpen, super.key});
  final Sanction sanction;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final actions = context.dependOnInheritedWidgetOfExactType<SanctionActions>();
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(sanctionMessage(context, sanction)),
          const SizedBox(height: 6),
          StarBridgeActionButton(
            controlKey: const Key('sanction-appeal'),
            kind: StarBridgeActionKind.secondary,
            onActivate: onOpen == null && actions == null
                ? null
                : (_) {
                    if (onOpen != null) {
                      onOpen!();
                    } else {
                      actions!.open(context);
                    }
                  },
            child: Text(AppStrings.of(context).text('settings.capability.accountSafety.title')),
          ),
        ],
      ),
    );
  }
}
