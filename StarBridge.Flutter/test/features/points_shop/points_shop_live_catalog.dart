import 'dart:convert';
import 'dart:io';

import 'package:starbridge_flutter/features/points_shop/bridge_points_client.dart';
import 'package:starbridge_flutter/features/points_shop/bridge_points_shop_port.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import '../daily_sign/daily_sign_fakes.dart';

/// The live server's catalog reply. The Host test "Live points catalog reaches
/// the shop unchanged" proves the bridge forwards exactly this content.
Map<String, Object?> liveCatalogReply() => jsonDecode(
  File('test/fixtures/points_shop/live_catalog.json').readAsStringSync(),
) as Map<String, Object?>;

/// Reads a bridge reply the way the shop does. Previews must use this with a
/// reply written by the Host test, never a hand-made server body.
Future<PointsCatalog> readBridgeCatalog(Map<String, Object?> reply) async {
  final host = DailySignTestHost((_) => reply);
  try {
    host.session.acceptHostCapabilities(['points.readCatalog']);
    final read = await BridgePointsShopPort(BridgePointsClient(host.session))
        .catalog();
    return (read as PointsReadOk<PointsCatalog>).value;
  } finally {
    await host.close();
  }
}
