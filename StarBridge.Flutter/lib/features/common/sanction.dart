/// A validated subset of a rejected command. No server text or destination.
final class Sanction {
  const Sanction._(this.type, this.expiresAt);

  final String type;
  final DateTime? expiresAt;

  static const labels = <String, (String, String, String)>{
    'warning': ('警告', '警告', 'a warning'),
    'chat_mute': ('聊天禁言', '聊天禁言', 'a chat mute'),
    'profile_restriction': ('个人资料限制', '個人資料限制', 'a profile restriction'),
    'room_creation_restriction': ('建房限制', '建立房間限制', 'a room creation restriction'),
    'room_participation_restriction': ('加入房间限制', '加入房間限制', 'a room participation restriction'),
    'fleet_participation_restriction': ('舰队参与限制', '艦隊參與限制', 'a fleet participation restriction'),
    'ship_media_upload_restriction': ('舰船图片上传限制', '艦船圖片上傳限制', 'a ship media upload restriction'),
    'social_restriction': ('社交限制', '社交限制', 'a social restriction'),
    'account_restriction': ('账号限制', '帳號限制', 'an account restriction'),
  };

  static Sanction? fromResult(Map<String, Object?> result) =>
      result['status'] == 'rejected' ? parse(result['sanction']) : null;

  static Sanction? parse(Object? value) {
    if (value is! Map || !value.containsKey('expiresAt')) return null;
    final type = value['restrictionType'], raw = value['expiresAt'];
    if (type is! String || !labels.containsKey(type)) return null;
    if (raw == null) return Sanction._(type, null);
    if (raw is! String) return null;
    // DateTime.tryParse alone normalizes invalid days and hours.
    final match = RegExp(
      r'^(\d{4})-(\d\d)-(\d\d)T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,16})?(?:Z|[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00))$',
    ).firstMatch(raw);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    if (year == 0 || month < 1 || month > 12 ||
        day < 1 || day > DateTime.utc(year, month + 1, 0).day) {
      return null;
    }
    final date = DateTime.tryParse(raw);
    return date == null ? null : Sanction._(type, date);
  }

  Map<String, Object?> toWire() => {
    'restrictionType': type,
    'expiresAt': expiresAt?.toUtc().toIso8601String(),
  };
}
