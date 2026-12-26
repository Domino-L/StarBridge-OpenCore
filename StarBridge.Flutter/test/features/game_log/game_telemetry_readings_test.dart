import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/game_log/bridge_game_telemetry.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

void main() {
  const vehicle = <String, Object?>{
    'displayName': null,
    'className': null,
    'manufacturer': null,
    'gear': null,
    'vtol': null,
    'masterMode': null,
    'coupled': true,
    'gSafe': null,
    'boostEngaged': null,
    'boostCritical': null,
    'spooled': null,
    'speed': 35,
    'hydrogen': null,
    'quantumFuel': null,
    'gCurrent': 2,
    'gPeak': null,
    'boostOutput': null,
    'boostReserves': null,
    'altitude': null,
    'radarAltitude': null,
    'verticalSpeed': null,
    'airDensity': null,
    'heading': null,
    'shieldLevel': null,
    'hull': null,
    'power': null,
    'annunciators': null,
    'shieldFaces': [0, 0.25],
  };
  const payload = <String, Object?>{
    'schemaVersion': 1,
    'actor': null,
    'vehicle': vehicle,
    'weapons': null,
    'quantum': null,
    'session': {
      'playedMs': 250,
      'jumps': 1,
      'jumpMetres': 42.5,
      'deaths': 0,
      'downs': 1,
      'ships': ['A'],
    },
  };

  test('vehicle class name is independent of the localized display name', () {
    final data = GameTelemetryReadings.parse({
      ...payload,
      'vehicle': {
        ...vehicle,
        'displayName': '闪电',
        'className': 'ANVL_Lightning_F8C',
      },
    });
    expect(data.vehicle?.displayName, '闪电');
    expect(data.vehicle?.className, 'ANVL_Lightning_F8C');
  });

  test('strict readings preserve missing values and numeric lists', () {
    final data = GameTelemetryReadings.parse(payload);
    expect(data.vehicle?.className, isNull);
    expect(data.vehicle?.shieldFaces, [0.0, .25]);
    expect(data.vehicle?.coupled, isTrue);
    expect(data.vehicle?.hydrogen, isNull);
    expect(data.session?.ships, ['A']);
    expect(data.actor, isNull);
    for (final invalid in [
      {...payload, 'unknown': 0},
      {...payload, 'schemaVersion': 1.0},
      {...payload}..remove('actor'),
      {...payload, 'actor': false},
      for (final bad in [
        {...vehicle, 'extra': null},
        {...vehicle}..remove('className'),
        {...vehicle, 'className': 1},
        {...vehicle, 'speed': '35'},
        {
          ...vehicle,
          'shieldFaces': [1, false],
        },
        {...vehicle, 'gear': 1.0},
        {...vehicle, 'coupled': 1},
      ])
        {...payload, 'vehicle': bad},
    ]) {
      expect(() => GameTelemetryReadings.parse(invalid), throwsFormatException);
    }
  });

  test('weapon readings discard only malformed groups', () {
    const group = <String, Object?>{
      'name': 'Laser_S2',
      'count': 3,
      'powered': 2,
      'ready': 1,
      'inPreset': 2,
    };
    final weapons = <String, Object?>{
      'total': 6,
      'powered': 4,
      'readyToFire': 2,
      'decoy': null,
      'noise': 0,
      'presetIndex': 0,
      'presetName': '主炮',
      'groups': [
        group,
        null,
        1,
        {...group, 'extra': 1},
        for (final key in group.keys) {...group}..remove(key),
        for (final key in group.keys) {...group, key: false},
        {...group, 'count': 1.0},
        {...group, 'name': 'Second'},
      ],
    };
    final data = GameTelemetryReadings.parse({...payload, 'weapons': weapons});
    final result = data.weapons!;
    expect(result.presetIndex, 0);
    expect(result.presetName, '主炮');
    expect(result.groups.map((g) => g.name), ['Laser_S2', 'Second']);
    final first = result.groups.first;
    expect(first.count, 3);
    expect(first.powered, 2);
    expect(first.ready, 1);
    expect(first.inPreset, 2);
    expect(() => result.groups.clear(), throwsUnsupportedError);
    for (final bad in [
      {...weapons, 'groups': false},
      {...weapons, 'presetIndex': '0'},
      {...weapons, 'presetName': 1},
      {...weapons}..remove('groups'),
    ]) {
      expect(() => TelemetryWeapons.parse(bad), throwsFormatException);
    }
  });

  test('trend wraps in order without filling missing samples', () {
    final trend = TelemetryTrend();
    for (var i = 0; i < 245; i++) {
      trend.append(
        GameTelemetryReadings(vehicle: TelemetryVehicle(speed: i.toDouble())),
      );
    }
    expect(trend.length, 240);
    expect(trend[0].speed, 5);
    expect(trend[239].speed, 244);
    expect(trend[0].health, isNull);
    expect(() => trend[240], throwsRangeError);
    trend.clear();
    expect(trend.length, 0);
  });

  test('construction and unused generation changes send no requests', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 0,
    );
    final requests = <String>[];
    final sub = pair.host.incoming.listen((e) => requests.add(e.name));
    final port = BridgeGameTelemetry(session);
    session.advanceGeneration(1);
    await Future<void>.delayed(Duration.zero);
    expect(requests, isEmpty);
    expect(port.trend.length, 0);
    port.dispose();
    await sub.cancel();
    await session.close();
  });
}
