enum OrganizationActivitySource {
  unknown,
  native,
  relay;

  static OrganizationActivitySource fromWire(Object? value) => switch (value) {
    'native' => native,
    'relay' => relay,
    _ => unknown,
  };
}
