import 'package:flutter/foundation.dart';
import 'package:starbridge_flutter/features/tools/blueprint_records_port.dart';
import 'package:starbridge_flutter/features/tools/catalog_port.dart';

class SampleBlueprintRecords extends ChangeNotifier
    implements BlueprintRecordsPort {
  SampleBlueprintRecords(this.names);
  final List<String> names;
  @override
  bool supported = true;
  @override
  bool get readable => supported;
  @override
  bool importSupported = true;
  bool imported = false;
  String? reason;
  final calls = <String>[];
  final failures = <String, String>{};
  String phase = 'discovering';
  int? pageSize;
  final cursors = <String?>[];
  bool invalidateNextCursor = false;
  @override
  Future<CatalogRow> request(
    String operation, [
    CatalogRow input = const {},
  ]) async {
    calls.add(operation);
    if (failures[operation] case final code?) {
      throw BlueprintRecordsFailure('blueprintRecords.$code');
    }
    switch (operation) {
      case 'read':
        final cursor = input['cursor'] as String?;
        cursors.add(cursor);
        if (cursor != null && invalidateNextCursor) {
          invalidateNextCursor = false;
          throw const BlueprintRecordsFailure(
            'blueprintRecords.invalidCursor',
          );
        }
        final start = cursor == null ? 0 : int.parse(cursor);
        final end = pageSize == null
            ? names.length
            : (start + pageSize!).clamp(0, names.length);
        return {
          'schemaVersion': 1,
          'partial': true,
          if (end < names.length) 'nextCursor': '$end',
          'records': <CatalogRow>[
            for (final (i, name) in names.indexed.skip(start).take(end - start))
              {
                'key': name.toUpperCase(),
                'name': name,
                'count': i + 1,
                'lastReceivedAt': DateTime.utc(
                  2026,
                  12,
                  17 - i,
                  12,
                ).toIso8601String(),
              },
          ],
          'total': names.length,
          'imported': imported,
          'importAvailable': reason == null,
          'importUnavailableReason': reason,
        };
      case 'importStart':
        return {'scanId': '00000000000000000000000000000001'};
      case 'importRead':
        if (phase == 'done') imported = true;
        return {
          'phase': phase,
          'filesTotal': 4,
          'filesDone': 2,
          'bytesDone': 25,
          'bytesTotal': 100,
          if (phase == 'done')
            'result': {
              'filesScanned': 4,
              'filesSkipped': 1,
              'added': 2,
              'alreadyKnown': 1,
              'receiptsFound': 3,
            },
        };
      case 'importCancel':
        return {'cancelled': true};
      default:
        throw StateError(operation);
    }
  }
}
