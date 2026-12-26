import '../../shared/relay_service_banner.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_segmented_control.dart';
import 'local_hangar_copy.dart';
import 'local_hangar_image_scope_port.dart';
import 'local_hangar_port.dart';

export 'local_hangar_image_scope_port.dart';

extension LocalHangarImageScopeCopy on LocalHangarCopy {
  String get sharingTitle => pick('共享', '共享', 'Sharing');
  String get othersSeeImage => pick('别人看到的图片', '別人看到的圖片', 'Image others see');
  String get ownImage => pick('我的图片', '我的圖片', 'My image');
  String get catalogImageOnly => pick('只用图鉴图', '只用圖鑑圖', 'Catalog image only');
  String get catalogImageTag => pick('图鉴图', '圖鑑圖', 'Catalog image');
  String get ownImageHint => pick(
    '共享机库时，别人看到你给这艘船设的图片。',
    '共享機庫時，別人看到你給這艘船設的圖片。',
    'In shared hangars, others see the image you set for this ship.',
  );
  String get catalogImageHint => pick(
    '别人只看到图鉴图。你自己这里照常显示。',
    '別人只看到圖鑑圖。你自己這裡照常顯示。',
    'Others see the catalog image only. You still see your image here.',
  );
  String get mediaPending => pick(
    '中转上的旧图片副本待处理。',
    '中轉上的舊圖片副本待處理。',
    'Previous relay image copies are pending cleanup.',
  );
  String get imageScopePending => pick(
    '已保存在本机，联网后会自动同步。',
    '已儲存在本機，連線後會自動同步。',
    'Saved on this computer. It will sync when you are back online.',
  );
  String get imageScopeFailure =>
      pick('没能保存，请重试。', '沒能儲存，請重試。', 'Could not save. Try again.');
}

/// The "共享" block under "这一艘" in ship details: one row, two choices.
class LocalHangarImageScopeSection extends StatefulWidget {
  const LocalHangarImageScopeSection({
    required this.ship,
    required this.port,
    required this.onChanged,
    super.key,
  });
  final LocalHangarShip ship;
  final LocalHangarImageScopePort port;

  /// Called after the local choice is saved, so the hangar view refreshes.
  final VoidCallback onChanged;

  @override
  State<LocalHangarImageScopeSection> createState() =>
      _LocalHangarImageScopeSectionState();
}

class _LocalHangarImageScopeSectionState
    extends State<LocalHangarImageScopeSection> {
  late bool _catalog = widget.ship.catalogImageOnly;
  bool _busy = false, _pending = false, _failed = false;

  Future<void> _set(bool catalog) async {
    if (_busy || catalog == _catalog) return;
    setState(() {
      _busy = true;
      _pending = false;
      _failed = false;
    });
    try {
      final result = await widget.port.setImageScope(
        catalog ? localHangarCatalogImageScope : 'own',
      );
      if (!mounted) return;
      setState(() {
        _catalog = result.catalogOnly;
        _pending = !result.synced;
      });
      widget.onChanged();
    } catch (error) {
      if (!mounted) return;
      setState(() => _failed = true);
      // The hangar moved on (a missed refresh, another device or page): reload
      // it so the next try uses the current revision instead of failing again.
      if (error is LocalHangarFailure &&
          error.code == 'hangar.revision_conflict') {
        widget.onChanged();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: relayServices,
    builder: (context, _) {
      final c = LocalHangarCopy(context), theme = Theme.of(context);
      return Column(
        key: const Key('hangar-image-scope-section'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const RelayServiceBanner([RelayService.shipImages]),
          Text(c.sharingTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(c.othersSeeImage),
              StarBridgeSegmentedControl<bool>(
                controlKey: const Key('hangar-image-scope'),
                value: _catalog,
                onChanged: _busy ? null : _set,
                segments: [
                  StarBridgeSegment(value: false, label: c.ownImage),
                  StarBridgeSegment(value: true, label: c.catalogImageOnly),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _catalog ? c.catalogImageHint : c.ownImageHint,
            style: theme.textTheme.bodySmall,
          ),
          if (_catalog && (RelayService.shipImages.blocked || _pending))
            Text(c.mediaPending, style: theme.textTheme.bodySmall),
          if (_failed || (_pending && !RelayService.shipImages.blocked))
            Semantics(
              liveRegion: true,
              child: Text(
                _failed ? c.imageScopeFailure : c.imageScopePending,
                key: const Key('hangar-image-scope-status'),
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      );
    },
  );
}
