/// Room and market profile targets carry Host-issued refs: exactly 32
/// lowercase hex characters (a GUID in N format). Anything else is plain text
/// rather than a clickable name the Host would reject (review P1-a).
final _hostReference = RegExp(r'^[0-9a-f]{32}$');

String? optionalUserReference(Object? value) =>
    value is String && _hostReference.hasMatch(value) ? value : null;

final _officialFleetReference = RegExp(r'^[0-9a-f]{64}$');

String? optionalOfficialFleetReference(Object? value) =>
    value is String &&
        value.length == 64 &&
        _officialFleetReference.hasMatch(value)
    ? value
    : null;
