import 'bridge_envelope.dart';

enum DailySignStatus { ok, unsupported, unavailable, signedOut, failed }

typedef DailySignAction = ({String key, String? roomTag});
typedef DailySignOdds = ({String key, int percent});

/// Citizen points this sign earned. `pending` means queued, not yet credited;
/// `highlight` is the server's call (absent means not highlighted).
typedef DailySignPoints = ({int base, int bonus, bool pending, bool highlight});

Map<String, Object?> _object(Object? value) =>
    value is Map<String, Object?> ? value : const {};
List<Object?> _list(Object? value) => value is List<Object?> ? value : const [];
String? _string(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
List<String> _strings(Object? value) =>
    _list(value).whereType<String>().toList();

final class DailySignTime {
  const DailySignTime(this.day, this.serverTime, this.nextResetAt);
  final String day;
  final DateTime serverTime;
  final DateTime nextResetAt;

  static DailySignTime? decode(Object? json) {
    final map = _object(json);
    final day = _string(map['beijingDate']);
    final now = DateTime.tryParse(_string(map['serverTime']) ?? '');
    final reset = DateTime.tryParse(_string(map['nextResetAt']) ?? '');
    return day != null &&
            RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) &&
            now != null &&
            reset != null
        ? DailySignTime(day, now, reset)
        : null;
  }
}

final class DailySign {
  DailySign._(
    this.id,
    this.day,
    this.createdAt,
    this.wordbookVersion,
    this.shipVersion,
    this._outcome,
    this._vehicle,
    this._facts,
    this._points,
  );

  final String id;
  final String day;
  final DateTime? createdAt;
  final int wordbookVersion;
  final int? shipVersion;
  final Map<String, Object?> _outcome, _vehicle, _facts, _points;

  String? get rarity => _string(_outcome['rarityKey']);
  String? get fortune => _string(_outcome['fortuneKey']);
  bool get blank => fortune == 'blank';
  String? get description => _string(_outcome['descriptionKey']);
  List<String> get nicknameKeys {
    final nickname = _object(_outcome['nickname']);
    return [
      if (_string(nickname['quantumKey']) case final key?)
        key
      else
        ...[
          _string(nickname['prefixKey']),
          _string(nickname['identityKey']),
        ].nonNulls,
    ];
  }

  List<DailySignAction> get good => _actions('good');
  List<DailySignAction> get bad => _actions('bad');

  List<DailySignAction> _actions(String field) => [
    for (final value in _list(_outcome[field]))
      if (_string(_object(value)['key']) case final key?)
        (
          key: key,
          roomTag: field == 'good' ? _string(_object(value)['roomTag']) : null,
        ),
  ];

  String? get hourEvent => _string(_object(_outcome['luckyHour'])['eventKey']);
  ({int start, int end})? get hourRange {
    final hour = _object(_outcome['luckyHour']);
    final start = hour['startMinute'], end = hour['endMinute'];
    return start is int &&
            end is int &&
            start >= 0 &&
            end > start &&
            end <= 1440
        ? (start: start, end: end)
        : null;
  }

  String? get number => _string(_outcome['luckyNumber']);
  List<String> get items => _strings(_outcome['itemKeys']);
  String? get performance => blank ? null : _string(_outcome['performanceKey']);
  String? get seed => _string(_outcome['presentationSeed']);
  String? get vehicleState => _string(_vehicle['state']);
  String? get shipKey => _string(_vehicle['shipKey']);
  bool? get owned => _facts['owned'] is bool ? _facts['owned'] as bool : null;
  int? get daysOwned =>
      _facts['daysOwned'] is int ? _facts['daysOwned'] as int : null;

  /// The ledger balance recorded in this sign's `points.balanceAfter`.
  int? get pointsBalance => switch (_points['balanceAfter']) {
    final int value when value >= 0 => value,
    _ => null,
  };

  /// Absent before the points ledger is live and for signs it never covered.
  DailySignPoints? get points {
    final base = _points['base'], bonus = _points['bonus'] ?? 0;
    final status = _points['status'];
    return base is int &&
            base > 0 &&
            bonus is int &&
            bonus >= 0 &&
            (status == 'credited' || status == 'pending')
        ? (
            base: base,
            bonus: bonus,
            pending: status == 'pending',
            highlight: _points['highlight'] == true,
          )
        : null;
  }

  static DailySign? decode(Object? json) {
    final map = _object(json);
    final id = _string(map['signId']), day = _string(map['signDate']);
    final version = map['wordbookVersion'];
    if (id == null ||
        day == null ||
        version is! int ||
        map['outcome'] is! Map) {
      return null;
    }
    return DailySign._(
      id,
      day,
      DateTime.tryParse(_string(map['createdAt']) ?? ''),
      version,
      map['shipVersion'] is int ? map['shipVersion'] as int : null,
      _object(map['outcome']),
      _object(map['vehicle']),
      _object(map['vehicleFacts']),
      _object(map['points']),
    );
  }
}

final class DailySignProbabilities {
  const DailySignProbabilities({
    required this.wordbookVersion,
    required this.rarities,
    required this.nonQuantum,
    required this.quantum,
  });

  final int wordbookVersion;
  final List<DailySignOdds> rarities, nonQuantum, quantum;

  static DailySignProbabilities? decode(Object? json) {
    final map = _object(json);
    final version = map['wordbookVersion'];
    if (map['schemaVersion'] != 1 || version is! int) return null;
    final rarities = _odds(map['rarities']);
    final nonQuantum = _odds(map['nonQuantumFortunes']);
    final quantum = _odds(map['quantumFortunes']);
    if (rarities == null || nonQuantum == null || quantum == null) return null;
    return DailySignProbabilities(
      wordbookVersion: version,
      rarities: rarities,
      nonQuantum: nonQuantum,
      quantum: quantum,
    );
  }

  static List<DailySignOdds>? _odds(Object? json) {
    final rows = _list(json);
    final odds = <DailySignOdds>[];
    for (final row in rows) {
      final map = _object(row);
      final key = _string(map['key']);
      final percent = map['percent'];
      if (key == null || percent is! int || percent < 0 || percent > 100) {
        return null;
      }
      odds.add((key: key, percent: percent));
    }
    return odds.fold(0, (sum, row) => sum + row.percent) == 100 ? odds : null;
  }
}

final class DailySignReply {
  const DailySignReply(
    this.status, {
    this.errorCode,
    this.time,
    this.sign,
    this.probabilities,
    this.owner,
    this.generation,
    this.pointsBalance,
  });

  final DailySignStatus status;
  final String? errorCode;
  final DailySignTime? time;
  final DailySign? sign;
  final DailySignProbabilities? probabilities;
  final BridgeAccountContext? owner;
  final int? generation;

  /// The reply's top-level `balance`, or the sign's `points.balanceAfter`.
  final int? pointsBalance;

  bool get dayMismatch => errorCode == 'DAILY_SIGN_DAY_MISMATCH';

  factory DailySignReply.decode(
    Map<String, Object?> map, {
    bool odds = false,
    BridgeAccountContext? owner,
    int? generation,
  }) {
    const invalid = DailySignReply(DailySignStatus.failed);
    if (map['schemaVersion'] != 1) return invalid;
    final status = switch (map['status']) {
      'ok' => DailySignStatus.ok,
      'unsupported' => DailySignStatus.unsupported,
      'unavailable' => DailySignStatus.unavailable,
      'signedOut' => DailySignStatus.signedOut,
      'failed' => DailySignStatus.failed,
      _ => null,
    };
    if (status == null) return invalid;
    final code = _string(map['errorCode']);
    if (status != DailySignStatus.ok) {
      return DailySignReply(status, errorCode: code);
    }
    if (odds) {
      final value = DailySignProbabilities.decode(map['probabilities']);
      return value == null
          ? invalid
          : DailySignReply(status, probabilities: value);
    }
    final time = DailySignTime.decode(map['time']);
    final sign = DailySign.decode(map['sign']);
    if (time == null ||
        !map.containsKey('sign') ||
        (map['sign'] != null && sign == null)) {
      return invalid;
    }
    return DailySignReply(
      status,
      errorCode: code,
      time: time,
      sign: sign,
      owner: owner,
      generation: generation,
      pointsBalance: switch (map['balance'] ?? sign?.pointsBalance) {
        final int value when value >= 0 => value,
        _ => null,
      },
    );
  }
}
