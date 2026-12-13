import 'dart:async';

import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge_models.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_wordbook.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_home.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../../_support/restricted_files.dart';

const signWordbookAsset = 'assets/daily-sign/wordbook-v59.json';

void testWithSignWords(String name, WidgetTesterCallback callback) =>
    restrictedTestWidgets(
      name,
      callback,
      kind: 'data',
      path: signWordbookAsset,
    );

const day = '2030-01-01';
const nextDay = '2030-01-02';

Map<String, Object?> fakeSign({
  String rarity = 'gold',
  String fortune = 'blessing',
  String? performance,
  String seed = '0123456789abcdef',
  String signDay = day,
  String? createdAt,
  bool withHour = true,
  bool withTag = true,
  bool owned = true,
}) => {
  'signId': 'synthetic-sign',
  'signDate': signDay,
  'createdAt': createdAt ?? '${signDay}T00:00:00Z',
  'wordbookVersion': 59,
  'shipVersion': 1,
  'outcome': {
    'rarityKey': rarity,
    'fortuneKey': fortune,
    'descriptionKey': 'desc.gold.good.001',
    'nickname': {
      'prefixKey': 'nickname.prefix.gold.good.001',
      'identityKey': 'nickname.identity.001',
    },
    'good': [
      {'key': 'action.001', 'roomTag': withTag ? 'pve_bounty' : null},
    ],
    'bad': [
      {'key': 'action.004', 'roomTag': null},
    ],
    'luckyHour': withHour ? {'startMinute': 540, 'endMinute': 600} : null,
    'luckyNumber': '42',
    'itemKeys': ['item.food.002'],
    'performanceKey': performance,
    'presentationSeed': seed,
  },
  'vehicle': {'state': 'SELECTED', 'shipKey': 'catalog-100i'},
  'vehicleFacts': {
    'owned': owned,
    'daysOwned': 192,
    'newestOwned': false,
    'largestOwned': false,
  },
};

Map<String, Object?> fakeReply({
  String status = 'ok',
  Map<String, Object?>? sign,
  String? code,
  String timeDay = day,
  String serverClock = '00:00:00',
}) => {
  'schemaVersion': 1,
  'status': status,
  'errorCode': code,
  'time': status == 'ok'
      ? {
          'serverTime': '${timeDay}T${serverClock}Z',
          'beijingDate': timeDay,
          'nextResetAt': '${timeDay}T16:00:00Z',
        }
      : null,
  'sign': sign,
};

Map<String, Object?> fakeOdds() => {
  'schemaVersion': 1,
  'status': 'ok',
  'time': null,
  'sign': null,
  'probabilities': {
    'schemaVersion': 1,
    'wordbookVersion': 59,
    'rarities': [
      {'key': 'iron', 'percent': 40},
      {'key': 'gold', 'percent': 60},
    ],
    'nonQuantumFortunes': [
      {'key': 'blessing', 'percent': 100},
    ],
    'quantumFortunes': [
      {'key': 'super-lucky', 'percent': 50},
      {'key': 'super-unlucky', 'percent': 50},
    ],
  },
};

typedef FakeHandler = FutureOr<Map<String, Object?>> Function(
  BridgeEnvelope request,
);

final class DailySignTestHost {
  DailySignTestHost(
    FakeHandler handle, {
    bool supported = true,
    String? drawTransportStatus,
    FakeHandler? handleAccount,
    BridgeErrorBody? Function(BridgeEnvelope request)? bridgeError,
    void Function(BridgeEnvelope request)? onResponseSent,
  }) {
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    if (supported) {
      session.acceptHostCapabilities([
        DailySignBridge.readMethod,
        DailySignBridge.detailMethod,
        DailySignBridge.drawMethod,
        DailySignBridge.probabilitiesMethod,
      ]);
    }
    _host = pair.host.incoming.listen((request) {
      if (request.name == 'bridge.cancel') return;
      unawaited(() async {
        seen.add(request);
        final isAccount = request.name == 'account.getCurrent';
        final value = isAccount && handleAccount == null
            ? {'schemaVersion': 1, 'state': 'signedIn'}
            : await (isAccount ? handleAccount! : handle)(request);
        if (session.isClosed) return;
        final failure = bridgeError?.call(request);
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: failure != null
                ? 'error'
                : request.name == DailySignBridge.drawMethod
                ? drawTransportStatus ?? 'ok'
                : 'ok',
            error:
                failure ??
                (request.name == DailySignBridge.drawMethod &&
                        drawTransportStatus == 'error'
                    ? const BridgeErrorBody(
                        code: 'dailySign.account_changed',
                        message: 'Account changed',
                        retryable: false,
                      )
                    : null),
            payload: value,
            accountContext: isAccount
                ? const BridgeAccountContext(
                    environment: 'test',
                    authority: 'synthetic',
                    subject: 'synthetic-subject',
                  )
                : request.accountContext,
          ),
        );
        onResponseSent?.call(request);
      }());
    });
  }

  final pair = InMemoryBridgeConnection.createPair();
  final seen = <BridgeEnvelope>[];
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _host;

  Future<void> accountChanged(int generation) => pair.host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'account.changed',
      sessionGeneration: generation,
      sequence: generation,
      payload: const {},
    ),
  );

  Future<void> close() async {
    await session.close();
    await _host.cancel();
    await pair.host.close();
  }
}

final class DailySignHarness extends DailySignTestHost {
  DailySignHarness(
    super.handle, {
    String? kind = 'scm',
    super.supported,
    super.drawTransportStatus,
    bool withShips = true,
    void Function(DailySignReply)? onDrawCommitted,
  }) {
    account = ValueNotifier(kind);
    controller = DailySignController(
      bridge: DailySignBridge(session),
      accountChanges: account,
      onDrawCommitted: onDrawCommitted,
      words: DailySignWordbookStore(
        bundle: _LocalFixtureBundle(withShips: withShips),
      ),
      accountScope: () => switch (account.value) {
        'scm' || 'linked' => account.value,
        _ => null,
      },
    );
    home = DailySignHome(
      controller,
      openRoom: (_, tag) => openedRooms.add(tag),
    );
  }

  final openedRooms = <String>[];
  late final ValueNotifier<String?> account;
  late final DailySignController controller;
  late final DailySignHome home;

  @override
  Future<void> close() async {
    controller.dispose();
    account.dispose();
    await super.close();
  }
}

// The real ships-v1.json is restricted data kept off the repository
// (DATA_RIGHTS.md); tests read a two-ship sample instead.
const shipTableAsset = 'assets/daily-sign/ships-v1.json';
const shipTableSample = 'test/features/daily_sign/fixtures/ships-v1.json';

final class _LocalFixtureBundle extends CachingAssetBundle {
  _LocalFixtureBundle({this.withShips = true});

  final bool withShips;

  String _path(String key) {
    if (key != shipTableAsset) return key;
    if (!withShips) throw FlutterError('Unable to load asset: $key');
    return shipTableSample;
  }

  @override
  Future<ByteData> load(String key) async =>
      ByteData.sublistView(File(_path(key)).readAsBytesSync());

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      File(_path(key)).readAsStringSync();
}
