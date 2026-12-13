import '../../app/localization/contract_collaboration_strings.dart';

/// Game.log evidence, with no notification receipt or action semantics.
class ContractLogRecord {
  const ContractLogRecord({
    required this.kind,
    required this.createdAt,
    required this.count,
    required this.displayName,
    this.contractTitle,
    this.elapsedSeconds,
    this.joined = false,
    this.previousSeconds,
  });

  final String kind, displayName;
  final DateTime createdAt;
  final int count;
  final String? contractTitle;
  final double? elapsedSeconds, previousSeconds;
  final bool joined;

  factory ContractLogRecord.parse(Map<String, Object?> row) {
    final kind = row['kind'], count = row['count'], name = row['displayName'];
    final title = row['contractTitle'], at = row['createdAt'];
    final elapsed = row['elapsedSeconds'], previous = row['previousSeconds'];
    final joined = row['joined'];
    final timed = kind == 'ContractCompleted' || kind == 'ContractFailed';
    if (!(const {'ContractShareAccepted', 'ContractShareLeft'}.contains(kind) ||
            contractOutcomeKinds.containsKey(kind)) ||
        kind is! String ||
        count is! int ||
        count <= 0 ||
        name is! String ||
        name.isEmpty ||
        name.length > 180 ||
        (title != null && (title is! String || title.length > 180)) ||
        at is! String ||
        DateTime.tryParse(at) == null ||
        !RegExp(r'(?:Z|[+-]\d\d:\d\d)$').hasMatch(at) ||
        joined is! bool ||
        (elapsed == null && (joined || previous != null)) ||
        (elapsed != null &&
            (!timed ||
                elapsed is! num ||
                !elapsed.isFinite ||
                elapsed < 0 ||
                elapsed > 43200 ||
                (previous != null &&
                    (kind != 'ContractCompleted' ||
                        previous is! num ||
                        !previous.isFinite ||
                        previous <= elapsed))))) {
      throw const FormatException('Invalid contract record');
    }
    return ContractLogRecord(
      kind: kind,
      createdAt: DateTime.parse(at),
      count: count,
      displayName: name,
      contractTitle: title as String?,
      elapsedSeconds: (elapsed as num?)?.toDouble(),
      joined: joined,
      previousSeconds: (previous as num?)?.toDouble(),
    );
  }
}

class ContractRecordsView {
  const ContractRecordsView(this.state, [this.items = const []]);
  final String state;
  final List<ContractLogRecord> items;
}

abstract interface class ContractRecordsPort {
  Future<ContractRecordsView> read();
}
