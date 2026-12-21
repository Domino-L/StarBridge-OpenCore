import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../features/overlay_settings/overlay_settings_module.dart';
import '../../features/overlay_settings/overlay_workspace_appearance_table.dart';
import '../../features/overlay_settings/overlay_workspace_rules.dart';
import '../../features/personal_profile/profile_showcase_editor_entry.dart';
import '../../features/points_shop/bridge_points_balance_source.dart';
import '../../features/points_shop/bridge_points_client.dart';
import '../../features/points_shop/bridge_points_shop_port.dart';
import '../../features/points_shop/points_intro_store.dart';
import '../../features/points_shop/points_scope.dart';
import '../../features/points_shop/points_shop_controller.dart';
import '../../features/points_shop/points_shop_feature.dart';
import '../../features/points_shop/points_shop_tab_store.dart';
import '../../features/points_shop/points_shop_models.dart' show PointsItemKind;
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../platform/bridge/daily_sign_bridge_models.dart';
import '../../shared/guide/guide_state_adapters.dart';
import '../feature_registry.dart';
import 'points_visor_switch.dart';
import '../routing/open_destination_intent.dart';

final class PointsShopComposition {
  PointsShopComposition(this._session, OverlaySettingsModule overlay) {
    _client = BridgePointsClient(_session);
    balance = BridgePointsBalanceSource(_client);
    final focus = PointsShopFocus();
    final enabled = ValueNotifier(_canReadBalance);
    final port = BridgePointsShopPort(_client, balance: balance);
    final controller = PointsShopController(
      port,
      tabStore: BridgePointsShopTabStore(_session),
    );
    var canRedeem = port.canRedeem;
    void invalidate() {
      focus.value = null;
      controller.invalidateAccount();
    }

    final stopGeneration = _session.observeGenerationChanges(
      (_, _) => invalidate(),
    );
    final events = _session.events.listen((event) {
      if (event.name == 'account.changed' &&
          event.sessionGeneration == _session.activeGeneration) {
        invalidate();
      }
    });
    final capabilities = _session.capabilitiesChanged.listen((_) {
      if (enabled.value != _canReadBalance) {
        enabled.value = _canReadBalance;
        invalidate();
      }
      if (canRedeem != port.canRedeem) {
        canRedeem = port.canRedeem;
        controller.redemptionCapabilityChanged();
      }
    });
    feature = createPointsShopFeature(
      controller,
      balance: balance,
      focus: focus,
      enabled: enabled,
      intro: GuidePointsIntroStore(BridgeGuideState(_session)),
      onUse: (context, item, _) {
        switch (item.kind) {
          case PointsItemKind.slot || PointsItemKind.background:
            if (!openOwnProfileShowcaseEditor(context)) {
              _open(context, '/profile');
            }
          case PointsItemKind.visor:
            _open(context, '/overlay?section=appearance');
          case PointsItemKind.celebration:
            _open(context, '/achievements');
          case PointsItemKind.small ||
              PointsItemKind.chatBubble ||
              PointsItemKind.unknown:
            break;
        }
      },
      onWearNow: (context, item, _) {
        final skin = overlayAppearanceTable
            .where(
              (entry) => entry.itemId == item.id && entry.entitlement != null,
            )
            .firstOrNull
            ?.id;
        final workspace = overlay.workspace;
        final view = workspace?.projection.value;
        if (skin != null &&
            workspace != null &&
            view?.busy == false &&
            !overlayAppearancesHiddenUntilV2.contains(skin) &&
            view?.snapshot?.appearances.any(
                  (entry) =>
                      entry.id == skin && entry.isAvailable && entry.isReleased,
                ) ==
                true) {
          workspace.updateSetting('skin', skin);
        } else {
          _open(context, '/overlay?section=appearance');
        }
      },
      visors: overlay.workspace == null
          ? null
          : OverlayPointsVisorSwitch(overlay.workspace!),
      onDispose: () {
        stopGeneration();
        unawaited(events.cancel());
        unawaited(capabilities.cancel());
        controller.dispose();
        focus.dispose();
        enabled.dispose();
        balance.dispose();
      },
    );
  }

  final BridgeClientSession _session;
  late final BridgePointsClient _client;
  late final BridgePointsBalanceSource balance;
  late final FeatureDescriptor feature;

  bool get _canReadBalance => _session.hostCapabilities.contains(
    BridgePointsClient.readSummaryCapability,
  );

  void onDrawCommitted(DailySignReply reply) {
    if (_canReadBalance) unawaited(balance.applyDailySignReply(reply));
  }

  void onScmRead(BridgeAccountContext owner, int generation) {
    if (!_session.hostCapabilities.contains('points.syncScm')) return;
    unawaited(_syncScm(owner, generation));
  }

  Future<void> _syncScm(BridgeAccountContext owner, int generation) async {
    try {
      await _client.syncScm(owner: owner, generation: generation);
    } on BridgeClientException {
      // Leave the next sync to the next successful SCM achievement read.
    } on BridgeFormatException {
      // A malformed sync reply has no impact on the achievement collection.
    }
  }
}

void _open(BuildContext context, String route) =>
    Actions.maybeInvoke(context, OpenDestinationIntent(route));
