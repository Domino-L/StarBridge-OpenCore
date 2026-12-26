import 'community_creation_port.dart';

// One ASCII character costs one unit, other Unicode scalars cost two.
// Limits are independent of the UI language, including mixed-language input.
int communityTextUnits(String value) =>
    value.runes.fold(0, (count, rune) => count + (rune <= 0x7f ? 1 : 2));

// .NET Trim uses Unicode White_Space. Dart trim also strips U+FEFF.
final _outerSpace = RegExp(
  r'^\p{White_Space}+|\p{White_Space}+$',
  unicode: true,
);

String communityIdentityTrim(String value) => value.contains('\ufeff')
    ? value.replaceAll(_outerSpace, '')
    : value.trim();

bool _hasControl(String text) =>
    text.runes.any((r) => r < 32 || (r >= 127 && r <= 159));

// D1086: LegacyFleetCreationRules.IsUnifiedIdeograph, including extensions
// A–J but not compatibility characters or holes between assigned ranges.
bool _isCodeRune(int r) => switch (r) {
  >= 0x30 && <= 0x39 || >= 0x41 && <= 0x5a || >= 0x61 && <= 0x7a => true,
  >= 0x3400 && <= 0x4dbf || >= 0x4e00 && <= 0x9fff => true,
  >= 0x20000 && <= 0x2a6df || >= 0x2a700 && <= 0x2b73f => true,
  >= 0x2b740 && <= 0x2b81d || >= 0x2b820 && <= 0x2cead => true,
  >= 0x2ceb0 && <= 0x2ebe0 || >= 0x2ebf0 && <= 0x2ee5d => true,
  >= 0x30000 && <= 0x3134a || >= 0x31350 && <= 0x33479 => true,
  _ => false,
};

final class CommunityCode {
  CommunityCode(String raw)
    : _folded = String.fromCharCodes(
        communityIdentityTrim(raw).runes.map((r) => switch (r) {
          0x3000 => 0x20,
          >= 0xff01 && <= 0xff5e => r - 0xfee0,
          _ => r,
        }),
      ),
      _control = _hasControl(raw);

  static const maxUnits = 10;
  final String _folded;
  final bool _control;
  late final int units = communityTextUnits(_folded);
  late final String? error = _validate();

  String? _validate() {
    // Validate before uppercasing so non-ASCII letters cannot become ASCII.
    if (_control || !_folded.runes.every(_isCodeRune)) return 'codeCharacters';
    if (_folded.isEmpty) return 'required';
    if (units < 3) return 'codeTooShort';
    if (units > maxUnits) return 'codeTooLong';
    return null;
  }

  String? get normalized => error == null ? _folded.toUpperCase() : null;
}

const communityProfileEditLimits = {
  'name': 32,
  'logoText': 16,
  'description': 400,
  'recruitingNote': 400,
  'websiteUrl': 256,
};

bool communityProfileTextFits(String field, String value) {
  if (field == 'name') {
    final runes = communityIdentityTrim(value).runes;
    return runes.isNotEmpty && runes.length <= 32 && !_hasControl(value);
  }
  final limit = communityProfileEditLimits[field];
  if (limit == null) return true;
  return (field == 'websiteUrl'
          ? value.runes.length
          : communityTextUnits(value)) <=
      limit;
}

class CommunityTagQuota {
  CommunityTagQuota(
    Iterable<String> selected,
    List<CommunityTagOption> options,
  ) {
    for (final id in selected.toSet()) {
      final matches = options.where((tag) => tag.id == id);
      if (matches.isEmpty) {
        unknown++;
        continue;
      }
      switch (matches.first.categoryId) {
        case 'core':
          core++;
          break;
        case 'style':
        case 'scale':
          style++;
          break;
        default:
          other++;
      }
    }
  }
  int core = 0, style = 0, other = 0, unknown = 0;
  int get reservedStyle => style.clamp(0, 2);
  int get shared => other + (style > 2 ? style - 2 : 0);
  bool get withinCapacity => core <= 3 && shared <= 5 && unknown == 0;
  bool get valid => core >= 1 && withinCapacity;
}
