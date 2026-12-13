import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../communities/community_workspace_copy.dart';
import '../hangar/local_hangar_copy.dart';
import '../hangar/ship_specifications_copy.dart';

class ShipInfoCopy {
  ShipInfoCopy(BuildContext context) : hangar = LocalHangarCopy(context);

  final LocalHangarCopy hangar;

  String get title => hangar.pick('舰船资料', '艦船資料', 'Ship details');
  String get price => hangar.priceLabel;
  String get mine => hangar.pick('我的这艘', '我的這艘', 'My ship');
  String get sharer => hangar.pick('分享者', '分享者', 'Shared by');
  String get origin => hangar.pick('来源', '來源', 'Origin');
  String get copyName => hangar.pick('复制船名', '複製船名', 'Copy ship name');
  String get sharedImage => hangar.pick('分享者的图', '分享者的圖', 'Shared image');
  String get catalogImage => hangar.pick('图鉴图', '圖鑑圖', 'Catalog image');

  String specificationsSource(String? version) => [
    hangar.pick(
      '规格来自 SCM 舰船资料',
      '規格來自 SCM 艦船資料',
      'Specifications from SCM ship data',
    ),
    if (version?.trim().isNotEmpty == true) hangar.specsVersion(version!),
  ].join(' · ');

  String spec(String key) => switch (key) {
    'width' => hangar.pick('宽', '寬', 'W'),
    'height' => hangar.pick('高', '高', 'H'),
    'cargo' => hangar.pick('货舱', '貨艙', 'Cargo'),
    'dps' => hangar.pick('武器 DPS', '武器 DPS', 'Weapon DPS'),
    'dps.pilotDps' => hangar.pick('驾驶员', '駕駛員', 'Pilot'),
    'dps.turretDps' => hangar.pick('炮塔', '炮塔', 'Turret'),
    _ => hangar.specLabel(key),
  };

  String? status(String? value) => switch (value?.trim().toLowerCase()) {
    'flyable' ||
    'ready' ||
    'flight ready' ||
    'flight-ready' ||
    '可飞' ||
    '可飛' => hangar.pick('可飞', '可飛', 'Flyable'),
    'concept' || 'in concept' || '概念' => hangar.pick('概念', '概念', 'Concept'),
    _ => null,
  };
}

class ShipInfoCopyNameAction extends StatelessWidget {
  const ShipInfoCopyNameAction(this.name, {super.key});

  final String name;

  Future<void> _copy(BuildContext context) async {
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: name));
    } catch (_) {
      copied = false;
    }
    if (!context.mounted) return;
    final copy = communityWorkspaceCopy[copied ? 'copied' : 'copyFailed']!;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      starBridgeTimedSnackBar(
        tone: copied ? ActionTone.success : ActionTone.danger,
        content: Text(LocalHangarCopy(context).pick(copy.$1, copy.$2, copy.$3)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => StarBridgeActionButton(
    controlKey: const Key('ship-info-copy-name'),
    kind: StarBridgeActionKind.secondary,
    onActivate: (_) => _copy(context),
    child: Text(ShipInfoCopy(context).copyName),
  );
}
