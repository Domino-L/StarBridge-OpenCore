// Local bridge schema v1. Null blocks and null values are distinct from zero.
typedef _Object = Map<String, Object?>;

const _invalid = FormatException('Invalid game telemetry readings.');

void _check(_Object data, Set<String> keys) {
  if (data.length != keys.length || !data.keys.every(keys.contains)) {
    throw _invalid;
  }
}

T? _scalar<T>(Object? value) => value is T? ? value : throw _invalid;

double? _number(Object? value) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) throw _invalid;
  return value.toDouble();
}

T? _block<T>(Object? value, T Function(_Object) parse) {
  if (value == null) return null;
  if (value is! _Object) throw _invalid;
  return parse(value);
}

List<T>? _list<T>(Object? value, T? Function(Object?) parse) {
  if (value == null) return null;
  if (value is! List) throw _invalid;
  return List<T>.unmodifiable(value.map((e) => parse(e) ?? (throw _invalid)));
}

final class TelemetryActor {
  const TelemetryActor({
    this.health,
    this.oxygen,
    this.bodyTemperature,
    this.hunger,
    this.thirst,
    this.heartRate,
    this.gravity,
    this.pressure,
    this.externalTemperature,
    this.radiationRate,
    this.seatName,
    this.jurisdiction,
    this.breathable,
  });

  final TelemetryGauge? health;
  final TelemetryGauge? oxygen;
  final TelemetryGauge? bodyTemperature;
  final TelemetryGauge? hunger;
  final TelemetryGauge? thirst;
  final double? heartRate;
  final double? gravity;
  final double? pressure;
  final double? externalTemperature;
  final double? radiationRate;
  final String? seatName;
  final TelemetryPlace? jurisdiction;
  final bool? breathable;

  factory TelemetryActor.parse(Map<String, Object?> data) {
    _check(data, const {
      'health',
      'oxygen',
      'bodyTemperature',
      'hunger',
      'thirst',
      'heartRate',
      'gravity',
      'pressure',
      'externalTemperature',
      'radiationRate',
      'seatName',
      'jurisdiction',
      'breathable',
    });

    return TelemetryActor(
      health: _block(data['health'], TelemetryGauge.parse),
      oxygen: _block(data['oxygen'], TelemetryGauge.parse),
      bodyTemperature: _block(data['bodyTemperature'], TelemetryGauge.parse),
      hunger: _block(data['hunger'], TelemetryGauge.parse),
      thirst: _block(data['thirst'], TelemetryGauge.parse),
      heartRate: _number(data['heartRate']),
      gravity: _number(data['gravity']),
      pressure: _number(data['pressure']),
      externalTemperature: _number(data['externalTemperature']),
      radiationRate: _number(data['radiationRate']),
      seatName: _scalar<String>(data['seatName']),
      jurisdiction: _block(data['jurisdiction'], TelemetryPlace.parse),
      breathable: _scalar<bool>(data['breathable']),
    );
  }
}

final class TelemetryVehicle {
  const TelemetryVehicle({
    this.displayName,
    this.className,
    this.manufacturer,
    this.gear,
    this.vtol,
    this.masterMode,
    this.coupled,
    this.gSafe,
    this.boostEngaged,
    this.boostCritical,
    this.spooled,
    this.speed,
    this.hydrogen,
    this.quantumFuel,
    this.gCurrent,
    this.gPeak,
    this.boostOutput,
    this.boostReserves,
    this.altitude,
    this.radarAltitude,
    this.verticalSpeed,
    this.airDensity,
    this.heading,
    this.shieldLevel,
    this.hull,
    this.power,
    this.annunciators,
    this.shieldFaces,
  });

  final String? displayName;
  final String? className;
  final String? manufacturer;
  final int? gear;
  final int? vtol;
  final int? masterMode;
  final bool? coupled;
  final bool? gSafe;
  final bool? boostEngaged;
  final bool? boostCritical;
  final bool? spooled;
  final double? speed;
  final double? hydrogen;
  final double? quantumFuel;
  final double? gCurrent;
  final double? gPeak;
  final double? boostOutput;
  final double? boostReserves;
  final double? altitude;
  final double? radarAltitude;
  final double? verticalSpeed;
  final double? airDensity;
  final double? heading;
  final double? shieldLevel;
  final double? hull;
  final TelemetryPower? power;
  final TelemetryAnnunciators? annunciators;
  final List<double>? shieldFaces;

  factory TelemetryVehicle.parse(Map<String, Object?> data) {
    _check(data, const {
      'displayName',
      'className',
      'manufacturer',
      'gear',
      'vtol',
      'masterMode',
      'coupled',
      'gSafe',
      'boostEngaged',
      'boostCritical',
      'spooled',
      'speed',
      'hydrogen',
      'quantumFuel',
      'gCurrent',
      'gPeak',
      'boostOutput',
      'boostReserves',
      'altitude',
      'radarAltitude',
      'verticalSpeed',
      'airDensity',
      'heading',
      'shieldLevel',
      'hull',
      'power',
      'annunciators',
      'shieldFaces',
    });

    return TelemetryVehicle(
      displayName: _scalar<String>(data['displayName']),
      className: _scalar<String>(data['className']),
      manufacturer: _scalar<String>(data['manufacturer']),
      gear: _scalar<int>(data['gear']),
      vtol: _scalar<int>(data['vtol']),
      masterMode: _scalar<int>(data['masterMode']),
      coupled: _scalar<bool>(data['coupled']),
      gSafe: _scalar<bool>(data['gSafe']),
      boostEngaged: _scalar<bool>(data['boostEngaged']),
      boostCritical: _scalar<bool>(data['boostCritical']),
      spooled: _scalar<bool>(data['spooled']),
      speed: _number(data['speed']),
      hydrogen: _number(data['hydrogen']),
      quantumFuel: _number(data['quantumFuel']),
      gCurrent: _number(data['gCurrent']),
      gPeak: _number(data['gPeak']),
      boostOutput: _number(data['boostOutput']),
      boostReserves: _number(data['boostReserves']),
      altitude: _number(data['altitude']),
      radarAltitude: _number(data['radarAltitude']),
      verticalSpeed: _number(data['verticalSpeed']),
      airDensity: _number(data['airDensity']),
      heading: _number(data['heading']),
      shieldLevel: _number(data['shieldLevel']),
      hull: _number(data['hull']),
      power: _block(data['power'], TelemetryPower.parse),
      annunciators: _block(data['annunciators'], TelemetryAnnunciators.parse),
      shieldFaces: _list(data['shieldFaces'], _number),
    );
  }
}

final class TelemetryPower {
  const TelemetryPower({
    this.powerplants,
    this.engines,
    this.weapons,
    this.coolers,
    this.lifeSupport,
    this.gravityGenerators,
    this.sensors,
    this.shieldGenerators,
    this.shieldEmitters,
  });

  final bool? powerplants;
  final bool? engines;
  final bool? weapons;
  final bool? coolers;
  final bool? lifeSupport;
  final bool? gravityGenerators;
  final bool? sensors;
  final bool? shieldGenerators;
  final bool? shieldEmitters;

  factory TelemetryPower.parse(Map<String, Object?> data) {
    _check(data, const {
      'powerplants',
      'engines',
      'weapons',
      'coolers',
      'lifeSupport',
      'gravityGenerators',
      'sensors',
      'shieldGenerators',
      'shieldEmitters',
    });

    return TelemetryPower(
      powerplants: _scalar<bool>(data['powerplants']),
      engines: _scalar<bool>(data['engines']),
      weapons: _scalar<bool>(data['weapons']),
      coolers: _scalar<bool>(data['coolers']),
      lifeSupport: _scalar<bool>(data['lifeSupport']),
      gravityGenerators: _scalar<bool>(data['gravityGenerators']),
      sensors: _scalar<bool>(data['sensors']),
      shieldGenerators: _scalar<bool>(data['shieldGenerators']),
      shieldEmitters: _scalar<bool>(data['shieldEmitters']),
    );
  }
}

final class TelemetryAnnunciators {
  const TelemetryAnnunciators({
    this.pwr,
    this.wpn,
    this.thr,
    this.shld,
    this.cool,
    this.qdrv,
    this.radr,
    this.prox,
    this.hit,
    this.misl,
  });

  final int? pwr;
  final int? wpn;
  final int? thr;
  final int? shld;
  final int? cool;
  final int? qdrv;
  final int? radr;
  final int? prox;
  final int? hit;
  final int? misl;

  factory TelemetryAnnunciators.parse(Map<String, Object?> data) {
    _check(data, const {
      'pwr',
      'wpn',
      'thr',
      'shld',
      'cool',
      'qdrv',
      'radr',
      'prox',
      'hit',
      'misl',
    });

    return TelemetryAnnunciators(
      pwr: _scalar<int>(data['pwr']),
      wpn: _scalar<int>(data['wpn']),
      thr: _scalar<int>(data['thr']),
      shld: _scalar<int>(data['shld']),
      cool: _scalar<int>(data['cool']),
      qdrv: _scalar<int>(data['qdrv']),
      radr: _scalar<int>(data['radr']),
      prox: _scalar<int>(data['prox']),
      hit: _scalar<int>(data['hit']),
      misl: _scalar<int>(data['misl']),
    );
  }
}

final class TelemetryWeaponGroup {
  const TelemetryWeaponGroup({
    required this.name,
    required this.count,
    required this.powered,
    required this.ready,
    required this.inPreset,
  });

  final String name;
  final int count;
  final int powered;
  final int ready;
  final int inPreset;

  static TelemetryWeaponGroup? tryParse(Object? value) {
    if (value is _Object && value.length == 5) {
      if (value case {
        'name': String name,
        'count': int count,
        'powered': int powered,
        'ready': int ready,
        'inPreset': int inPreset,
      }) {
        return TelemetryWeaponGroup(
          name: name,
          count: count,
          powered: powered,
          ready: ready,
          inPreset: inPreset,
        );
      }
    }
    return null;
  }
}

final class TelemetryWeapons {
  const TelemetryWeapons({
    this.total,
    this.powered,
    this.readyToFire,
    this.decoy,
    this.noise,
    this.groups = const [],
    this.presetIndex,
    this.presetName,
  });

  final int? total;
  final int? powered;
  final int? readyToFire;
  final int? decoy;
  final int? noise;
  final List<TelemetryWeaponGroup> groups;
  final int? presetIndex;
  final String? presetName;

  factory TelemetryWeapons.parse(Map<String, Object?> data) {
    _check(data, const {
      'total',
      'powered',
      'readyToFire',
      'decoy',
      'noise',
      'groups',
      'presetIndex',
      'presetName',
    });
    final groups = data['groups'];
    if (groups is! List) throw _invalid;

    return TelemetryWeapons(
      total: _scalar<int>(data['total']),
      powered: _scalar<int>(data['powered']),
      readyToFire: _scalar<int>(data['readyToFire']),
      decoy: _scalar<int>(data['decoy']),
      noise: _scalar<int>(data['noise']),
      groups: List<TelemetryWeaponGroup>.unmodifiable(
        groups
            .map(TelemetryWeaponGroup.tryParse)
            .whereType<TelemetryWeaponGroup>(),
      ),
      presetIndex: _scalar<int>(data['presetIndex']),
      presetName: _scalar<String>(data['presetName']),
    );
  }
}

final class TelemetrySession {
  const TelemetrySession({
    this.playedMs,
    this.jumps,
    this.deaths,
    this.downs,
    this.jumpMetres,
    this.ships,
  });

  final int? playedMs;
  final int? jumps;
  final int? deaths;
  final int? downs;
  final double? jumpMetres;
  final List<String>? ships;

  factory TelemetrySession.parse(Map<String, Object?> data) {
    _check(data, const {
      'playedMs',
      'jumps',
      'deaths',
      'downs',
      'jumpMetres',
      'ships',
    });

    return TelemetrySession(
      playedMs: _scalar<int>(data['playedMs']),
      jumps: _scalar<int>(data['jumps']),
      deaths: _scalar<int>(data['deaths']),
      downs: _scalar<int>(data['downs']),
      jumpMetres: _number(data['jumpMetres']),
      ships: _list(data['ships'], _scalar<String>),
    );
  }
}

final class TelemetryQuantum {
  const TelemetryQuantum({
    this.state,
    this.spool,
    this.calibration,
    this.etaSeconds,
    this.destination,
    this.jumpFrom,
    this.remainingM,
    this.jumpStartRemainingM,
  });

  final int? state;
  final double? spool;
  final double? calibration;
  final double? etaSeconds;
  final TelemetryPlace? destination;
  final TelemetryPlace? jumpFrom;
  final double? remainingM;
  final double? jumpStartRemainingM;

  factory TelemetryQuantum.parse(Map<String, Object?> data) {
    _check(data, const {
      'state',
      'spool',
      'calibration',
      'etaSeconds',
      'destination',
      'jumpFrom',
      'remainingM',
      'jumpStartRemainingM',
    });

    return TelemetryQuantum(
      state: _scalar<int>(data['state']),
      spool: _number(data['spool']),
      calibration: _number(data['calibration']),
      etaSeconds: _number(data['etaSeconds']),
      destination: _block(data['destination'], TelemetryPlace.parse),
      jumpFrom: _block(data['jumpFrom'], TelemetryPlace.parse),
      remainingM: _number(data['remainingM']),
      jumpStartRemainingM: _number(data['jumpStartRemainingM']),
    );
  }
}

final class TelemetryGauge {
  const TelemetryGauge({this.current, this.max});

  final double? current;
  final double? max;

  factory TelemetryGauge.parse(Map<String, Object?> data) {
    _check(data, const {'current', 'max'});

    return TelemetryGauge(
      current: _number(data['current']),
      max: _number(data['max']),
    );
  }
}

final class TelemetryPlace {
  const TelemetryPlace({this.id, this.displayName});

  final String? id;
  final String? displayName;

  factory TelemetryPlace.parse(Map<String, Object?> data) {
    _check(data, const {'id', 'displayName'});

    return TelemetryPlace(
      id: _scalar<String>(data['id']),
      displayName: _scalar<String>(data['displayName']),
    );
  }
}

final class GameTelemetryReadings {
  const GameTelemetryReadings({
    this.actor,
    this.vehicle,
    this.weapons,
    this.quantum,
    this.session,
  });

  final TelemetryActor? actor;
  final TelemetryVehicle? vehicle;
  final TelemetryWeapons? weapons;
  final TelemetryQuantum? quantum;
  final TelemetrySession? session;

  factory GameTelemetryReadings.parse(Map<String, Object?> data) {
    _check(data, const {
      'schemaVersion',
      'actor',
      'vehicle',
      'weapons',
      'quantum',
      'session',
    });
    if (data['schemaVersion'] is! int || data['schemaVersion'] != 1) {
      throw _invalid;
    }
    return GameTelemetryReadings(
      actor: _block(data['actor'], TelemetryActor.parse),
      vehicle: _block(data['vehicle'], TelemetryVehicle.parse),
      weapons: _block(data['weapons'], TelemetryWeapons.parse),
      quantum: _block(data['quantum'], TelemetryQuantum.parse),
      session: _block(data['session'], TelemetrySession.parse),
    );
  }
}
