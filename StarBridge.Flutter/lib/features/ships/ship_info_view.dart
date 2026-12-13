import 'package:flutter/material.dart';

import '../hangar/ship_specifications_port.dart';

class ShipInfoView {
  const ShipInfoView({
    required this.name,
    required this.model,
    this.subtitle,
    this.manufacturer,
    this.role,
    this.category,
    this.size,
    this.status,
    this.formerlyOwned = false,
    this.priceCents,
    this.hero,
    this.heroControl,
    this.specifications,
    this.mine,
    this.sharer,
    this.extra = const [],
    this.actions = const [],
    this.close,
    this.heroKey,
    this.nameKey,
  });

  final String name, model;
  final String? subtitle, manufacturer, role, category, size, status;
  final bool formerlyOwned;
  final int? priceCents;
  final Widget? hero, heroControl, sharer, close;
  final ShipInfoSpecifications? specifications;
  final ShipInfoMine? mine;
  final List<Widget> extra, actions;
  final Key? heroKey, nameKey;
}

/// Local display data. This model has no wire representation.
class ShipInfoMine {
  const ShipInfoMine({
    this.acquiredOn,
    this.origin,
    this.fromModel,
    this.removedOn,
  });

  final DateTime? acquiredOn, removedOn;
  final String? origin;
  final ShipInfoOriginModel? fromModel;
}

typedef ShipInfoOriginModel = ({String title, String? cn, String? tw});

class ShipInfoSpecCell {
  const ShipInfoSpecCell(this.key, this.values, [this.details = const []]);

  final String key;
  final List<ShipSpecificationField> values, details;
}

class ShipInfoSpecifications {
  const ShipInfoSpecifications(this.cells, this.dataVersion);

  final List<ShipInfoSpecCell> cells;
  final String? dataVersion;

  static ShipInfoSpecifications? parse(Map<String, Object?>? raw) {
    if (raw == null || raw['state'] != 'ready') return null;
    final ShipSpecifications parsed;
    try {
      parsed = ShipSpecifications.fromJson(raw);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
    if (parsed.stale) return null;

    final fields = <String, ShipSpecificationField>{};
    for (final group in parsed.groups) {
      for (final field in group.fields) {
        final value = field.value.trim();
        if (value.isEmpty || value == '—') continue;
        fields.putIfAbsent(field.key, () => field);
      }
    }
    final cells = [
      if (fields['length'] case final length?)
        ShipInfoSpecCell(
          'length',
          [length],
          [?fields['width'], ?fields['height']],
        ),
      if (fields['crew'] case final crew?)
        ShipInfoSpecCell('crew', [crew], [?fields['seats']]),
      if (fields['cargo'] case final cargo?) ShipInfoSpecCell('cargo', [cargo]),
      if (fields['flight.speed.scm'] case final scm?)
        ShipInfoSpecCell(
          'flight.speed.scm',
          [scm],
          [?fields['flight.speed.max']],
        ),
      if (fields.containsKey('dps.pilotDps') ||
          fields.containsKey('dps.turretDps'))
        ShipInfoSpecCell('dps', [
          ?fields['dps.pilotDps'],
          ?fields['dps.turretDps'],
        ]),
      if (fields['shield.hp'] case final shield?)
        ShipInfoSpecCell('shield.hp', [shield]),
    ];
    return cells.isEmpty
        ? null
        : ShipInfoSpecifications(cells, parsed.dataVersion);
  }
}
