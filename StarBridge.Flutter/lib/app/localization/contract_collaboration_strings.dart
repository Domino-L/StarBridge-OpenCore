import 'app_strings.dart';

const contractCollaborationCn = {
  'contractCollaboration.recordsTitle': '识别到的合约事件',
  'contractCollaboration.recordsEmpty': '最近 30 天没有识别到合约事件',
  'contractCollaboration.recordsLoading': '正在读取合约记录…',
  'contractCollaboration.recordsSignedOut': '登录后查看当前账号的合约记录',
  'contractCollaboration.recordsUnavailable': '暂时无法读取合约记录',
  'contractCollaboration.category': '合约',
  'contractCollaboration.teammate': '一名队友',
  'contractCollaboration.teammates': '{count} 名队友',
  'contractCollaboration.namedGroup': '{name} 等 {count} 人',
  'contractCollaboration.accepted': '接受了你共享的合约',
  'contractCollaboration.left': '离开了合约',
  'contractCollaboration.unnamed': '一份合约',
  'contractCollaboration.completed': '完成',
  'contractCollaboration.failed': '合约失败',
  'contractCollaboration.abandoned': '已放弃',
  'contractCollaboration.ended': '合约已结束',
  'contractCollaboration.ownAccepted': '已接受',
  'contractCollaboration.limitTitle': '接不了新合约',
  'contractCollaboration.limitBody': '合约数已满',
  'contractCollaboration.record': '新纪录',
  'contractCollaboration.minutes': '{m} 分 {s} 秒',
  'contractCollaboration.hours': '{h} 小时 {m} 分',
  'contractCollaboration.elapsed': '用时 {time}',
  'contractCollaboration.joined': '从你加入算',
  'contractCollaboration.previous': '原最快 {time}',
};

const contractCollaborationTw = {
  'contractCollaboration.recordsTitle': '識別到的合約事件',
  'contractCollaboration.recordsEmpty': '最近 30 天沒有識別到合約事件',
  'contractCollaboration.recordsLoading': '正在讀取合約記錄…',
  'contractCollaboration.recordsSignedOut': '登入後查看目前帳號的合約記錄',
  'contractCollaboration.recordsUnavailable': '暫時無法讀取合約記錄',
  'contractCollaboration.category': '合約',
  'contractCollaboration.teammate': '一名隊友',
  'contractCollaboration.teammates': '{count} 名隊友',
  'contractCollaboration.namedGroup': '{name} 等 {count} 人',
  'contractCollaboration.accepted': '接受了你共享的合約',
  'contractCollaboration.left': '離開了合約',
  'contractCollaboration.unnamed': '一份合約',
  'contractCollaboration.completed': '完成',
  'contractCollaboration.failed': '合約失敗',
  'contractCollaboration.abandoned': '已放棄',
  'contractCollaboration.ended': '合約已結束',
  'contractCollaboration.ownAccepted': '已接受',
  'contractCollaboration.limitTitle': '接不了新合約',
  'contractCollaboration.limitBody': '合約數已滿',
  'contractCollaboration.record': '新紀錄',
  'contractCollaboration.minutes': '{m} 分 {s} 秒',
  'contractCollaboration.hours': '{h} 小時 {m} 分',
  'contractCollaboration.elapsed': '用時 {time}',
  'contractCollaboration.joined': '從你加入算',
  'contractCollaboration.previous': '原最快 {time}',
};

const contractCollaborationEn = {
  'contractCollaboration.recordsTitle': 'Recognized contract events',
  'contractCollaboration.recordsEmpty':
      'No contract events recognized in the last 30 days',
  'contractCollaboration.recordsLoading': 'Loading contract records…',
  'contractCollaboration.recordsSignedOut':
      'Sign in to view contract records for this account',
  'contractCollaboration.recordsUnavailable':
      'Contract records could not be read',
  'contractCollaboration.category': 'Contracts',
  'contractCollaboration.teammate': 'A teammate',
  'contractCollaboration.teammates': '{count} teammates',
  'contractCollaboration.namedPair': '{name} and one other',
  'contractCollaboration.namedGroup': '{name} and {others} others',
  'contractCollaboration.accepted': 'accepted your shared contract',
  'contractCollaboration.left': 'left the contract',
  'contractCollaboration.unnamed': 'a contract',
  'contractCollaboration.completed': 'Completed',
  'contractCollaboration.failed': 'Failed',
  'contractCollaboration.abandoned': 'Abandoned',
  'contractCollaboration.ended': 'Ended',
  'contractCollaboration.ownAccepted': 'Accepted',
  'contractCollaboration.limitTitle': 'Unable to accept a new contract',
  'contractCollaboration.limitBody': 'Contract limit reached',
  'contractCollaboration.record': 'New record',
  'contractCollaboration.minutes': '{m} min {s} sec',
  'contractCollaboration.hours': '{h} h {m} min',
  'contractCollaboration.elapsed': 'Time: {time}',
  'contractCollaboration.joined': 'since you joined',
  'contractCollaboration.previous': 'previous best {time}',
};

(String, String) contractCollaborationCopy(
  AppStrings strings, {
  required String kind,
  required int count,
  required String? contract,
  required String? displayName,
  double? elapsedSeconds,
  bool joined = false,
  double? previousSeconds,
}) {
  String text(String key) => strings.text('contractCollaboration.$key');
  final outcome = contractOutcomeKinds[kind];
  if (outcome != null) {
    return _outcomeCopy(
      strings,
      outcome,
      contract,
      elapsedSeconds,
      joined,
      previousSeconds,
    );
  }
  final name = displayName == '一名队友' ? null : displayName;
  final title = switch ((count, name)) {
    (1, null) => text('teammate'),
    (1, final String callsign) => callsign,
    (_, null) => text('teammates'),
    (2, _) when strings.locale.languageCode == 'en' => text('namedPair'),
    _ => text('namedGroup'),
  };
  final action = text(kind == 'ContractShareAccepted' ? 'accepted' : 'left');
  return (
    title
        .replaceAll('{count}', '$count')
        .replaceAll('{others}', '${count - 1}')
        .replaceAll('{name}', name ?? ''),
    '$action · ${contract ?? text('unnamed')}',
  );
}

const contractOutcomeKinds = <String, String>{
  'ContractCompleted': 'completed',
  'ContractFailed': 'failed',
  'ContractAbandoned': 'abandoned',
  'ContractClosed': 'ended',
  'ContractOwnAccepted': 'ownAccepted',
  'ContractLimitReached': 'limitTitle',
};

(String, String) _outcomeCopy(
  AppStrings strings,
  String kind,
  String? contract,
  double? elapsed,
  bool joined,
  double? previous,
) {
  String text(String key) => strings.text('contractCollaboration.$key');
  if (kind == 'limitTitle') return (text(kind), text('limitBody'));
  final zh = strings.locale.languageCode == 'zh';
  final name = contract == null
      ? text('unnamed')
      : (zh ? '《$contract》' : contract);
  var title = zh ? '${text(kind)}$name' : '${text(kind)} $name';
  if (elapsed == null) return (title, '');
  if (previous != null) title += '${zh ? '' : ' '}· ${text('record')}';
  String duration(double seconds) {
    final total = seconds.floor();
    final hours = total ~/ 3600;
    final minutes = '${total ~/ 60 % 60}';
    return text(hours > 0 ? 'hours' : 'minutes')
        .replaceAll('{h}', '$hours')
        .replaceAll('{m}', hours > 0 ? minutes.padLeft(2, '0') : minutes)
        .replaceAll('{s}', '${total % 60}'.padLeft(2, '0'));
  }

  final notes = [
    if (joined) text('joined'),
    if (previous != null)
      text('previous').replaceAll('{time}', duration(previous)),
  ];
  final detail = text('elapsed').replaceAll('{time}', duration(elapsed));
  if (notes.isEmpty) return (title, detail);
  return (
    title,
    zh ? '$detail（${notes.join('，')}）' : '$detail (${notes.join(', ')})',
  );
}
