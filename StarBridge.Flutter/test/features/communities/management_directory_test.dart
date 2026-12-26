import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:starbridge_flutter/features/communities/community_management_directory.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import 'community_workspace_test.dart' show workspacePayload;

class _Port implements CommunityWorkspacePort {
  int total = 101;
  final offsets = <int>[];
  @override
  Future<CommunityWorkspace> readWorkspace(
    String targetRef,
    String query,
    int offset,
  ) async {
    offsets.add(offset);
    final data = workspacePayload(target: targetRef, query: query);
    final row = (data['members'] as List).first as Map<String, Object?>;
    return CommunityWorkspace.parse({
      ...data,
      'offset': offset,
      'totalCount': total,
      'matchedCount': total,
      'next': offset + 20 < total ? offset + 20 : null,
      'members': [
        for (int i = offset; i < offset + 20 && i < total; i++)
          {
            ...row,
            'memberRef': i.toRadixString(16).padLeft(32, '0'),
            'callsign': '成员$i',
            'isSelf': false,
            'roleTitle': '领航员',
          },
      ],
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });
  for (final size in [25, 50, 100]) {
    test(
      '20 rows per request, display $size, retain tail and recover after removal',
      () async {
        final port = _Port();
        final d = CommunityManagementPages(port, 'a' * 32);
        addTearDown(d.dispose);
        await d.load(pageSize: size, query: ' 成员 ');
        expect(d.members.length, size);
        expect(d.search, '成员');
        final first = d.members.first.memberRef;
        d.toggle(first);
        for (var p = 2; p <= d.pages; p++) {
          await d.load(number: p);
          expect(d.members.first.callsign, '成员${(p - 1) * size}');
        }
        expect(d.selected, contains(first));
        expect(port.offsets, [0, 20, 40, 60, 80, 100]);
        expect(d.members.single.callsign, '成员100');
        port.total--;
        await d.refresh(removed: d.members.single.memberRef);
        expect(d.page, 100 ~/ size);
        expect(d.members.last.callsign, '成员99');
        expect(d.failed, false);
      },
    );
  }
}
