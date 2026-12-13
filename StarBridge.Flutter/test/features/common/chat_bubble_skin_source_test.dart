import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';

Future<void> flushLookups() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'seen authors are deduplicated and sent in batches of at most 100',
    () async {
      final batches = <List<String>>[];
      final source = ChatBubbleSkinSource(
        lookup: (refs) async {
          batches.add(refs);
          return {for (final ref in refs) ref: (itemId: ref, version: 1)};
        },
      );
      addTearDown(source.dispose);
      for (var i = 0; i < 201; i++) {
        source.enter('sender-$i');
      }
      source.enter('sender-0');
      source.itemFor('unseen');
      await flushLookups();
      expect(batches.map((batch) => batch.length), [100, 100, 1]);
      expect(batches.expand((batch) => batch).toSet(), hasLength(201));
      expect(batches.expand((batch) => batch), isNot(contains('unseen')));
      expect(source.itemFor('sender-200').value, 'sender-200');
    },
  );

  test('updates only the affected author when its version changes', () async {
    final batches = <List<String>>[];
    var version = 1;
    final source = ChatBubbleSkinSource(
      lookup: (refs) async {
        batches.add(refs);
        return {
          for (final ref in refs)
            ref: (itemId: '$ref-$version', version: version),
        };
      },
    );
    addTearDown(source.dispose);
    source.enter('one');
    source.enter('two');
    await flushLookups();
    var otherChanges = 0;
    source.itemFor('two').addListener(() => otherChanges++);
    source.leave('one');
    source.enter('one');
    source.updateVersion('one', 1);
    await flushLookups();
    expect(batches, [
      ['one', 'two'],
    ]);
    version = 2;
    source.updateVersion('one', 2);
    await flushLookups();
    expect(batches, [
      ['one', 'two'],
      ['one'],
    ]);
    expect(source.itemFor('one').value, 'one-2');
    expect(otherChanges, 0);
  });

  test(
    'account switches and sign-out clear results and fence late reads',
    () async {
      final first = Completer<Map<String, ChatBubbleSelection>>();
      var calls = 0;
      final source = ChatBubbleSkinSource(
        lookup: (refs) async {
          if (++calls == 1) return first.future;
          return {'sender': (itemId: 'current', version: 2)};
        },
      );
      addTearDown(source.dispose);
      source.setAccount(1);
      source.enter('sender');
      await flushLookups();
      source.setAccount(2);
      expect(source.itemFor('sender').value, isNull);
      source.enter('sender');
      await flushLookups();
      first.complete({'sender': (itemId: 'stale', version: 1)});
      await flushLookups();
      expect(source.itemFor('sender').value, 'current');
      source.setAccount(null);
      expect(source.itemFor('sender').value, isNull);
      expect(calls, 2);
    },
  );

  test(
    'failed and incomplete queries keep the skin and allow later retries',
    () async {
      var calls = 0;
      final source = ChatBubbleSkinSource(
        lookup: (_) async {
          if (++calls == 2) throw StateError('unavailable');
          if (calls == 3) return {};
          return {
            'sender': (
              itemId: calls == 1 ? 'equipped' : 'updated',
              version: calls,
            ),
          };
        },
      );
      addTearDown(source.dispose);
      source.enter('sender');
      await flushLookups();
      expect(source.itemFor('sender').value, 'equipped');
      source.updateVersion('sender', 2);
      await flushLookups();
      expect(source.itemFor('sender').value, 'equipped');
      expect(calls, 2);
      source.leave('sender');
      source.enter('sender');
      await flushLookups();
      expect(calls, 3);
      expect(source.itemFor('sender').value, 'equipped');
      source.updateVersion('sender', '2');
      await flushLookups();
      expect(calls, 4);
      expect(source.itemFor('sender').value, 'updated');
    },
  );

  testWidgets(
    'mixed notification and response versions compare and deduplicate',
    (tester) async {
      final reads = <Completer<Map<String, ChatBubbleSelection>>>[];
      final source = ChatBubbleSkinSource(
        lookup: (_) {
          final read = Completer<Map<String, ChatBubbleSelection>>();
          reads.add(read);
          return read.future;
        },
      );
      addTearDown(source.dispose);
      final item = source.itemFor('sender');
      source.enter('sender');
      await tester.pump();
      reads.single.complete({'sender': (itemId: 'cached', version: 6)});
      await tester.pump();
      expect(item.value, 'cached');

      source.updateVersion('sender', '8');
      await tester.pump();
      expect(reads, hasLength(2));
      reads[1].complete({'sender': (itemId: 'stale', version: 7)});
      await tester.pump();
      expect(item.value, 'cached');

      source.updateVersion('sender', (itemId: 'latest', version: 8));
      await tester.pump();
      expect(reads, hasLength(3));
      reads[2].complete({'sender': (itemId: 'latest', version: '8')});
      await tester.pump();
      expect(item.value, 'latest');
      source.updateVersion('sender', 8);
      source.updateVersion('sender', (itemId: 'latest', version: '8'));
      await tester.pump();
      expect(reads, hasLength(3));
    },
  );

  testWidgets('a late read cannot overwrite the newer cached version', (
    tester,
  ) async {
    final reads = <Completer<Map<String, ChatBubbleSelection>>>[];
    final source = ChatBubbleSkinSource(
      lookup: (_) {
        final read = Completer<Map<String, ChatBubbleSelection>>();
        reads.add(read);
        return read.future;
      },
    );
    addTearDown(source.dispose);
    final item = source.itemFor('sender');
    source.enter('sender');
    await tester.pump();
    final first = reads.single;

    source.updateVersion('sender', 8);
    await tester.pump();
    expect(reads, hasLength(2));
    reads[1].complete({'sender': (itemId: 'latest', version: 9)});
    await tester.pump();
    expect(item.value, 'latest');
    first.complete({'sender': (itemId: 'stale', version: 7)});
    await tester.pump();
    expect(item.value, 'latest');

    source.updateVersion('sender', 8);
    await tester.pump();
    expect(reads, hasLength(2));
  });

  test('a current version 8 read cannot overwrite cached version 9', () async {
    var calls = 0;
    final source = ChatBubbleSkinSource(
      lookup: (_) async {
        if (++calls == 3) return {};
        return {
          'sender': switch (calls) {
            1 => (itemId: 'original', version: 6),
            2 => (itemId: 'latest', version: 9),
            _ => (itemId: 'older', version: '8'),
          },
        };
      },
    );
    addTearDown(source.dispose);
    source.enter('sender');
    await flushLookups();
    source.updateVersion('sender', (itemId: 'latest', version: 8));
    await flushLookups();
    expect(source.itemFor('sender').value, 'latest');
    // The projector briefly has no version. Its incomplete read cannot move
    // the cache, and the restored observation starts a current version-8 read.
    source.updateVersion('sender', (itemId: 'latest', version: null));
    await flushLookups();
    source.updateVersion('sender', (itemId: 'latest', version: 8));
    await flushLookups();
    expect(calls, 4);
    expect(source.itemFor('sender').value, 'latest');
  });

  test('only an explicit unversioned reset clears a versioned skin', () async {
    var calls = 0;
    final source = ChatBubbleSkinSource(
      lookup: (_) async => {
        'sender': (++calls == 1)
            ? (itemId: 'equipped', version: 9)
            : (itemId: null, version: null),
      },
    );
    addTearDown(source.dispose);
    source.enter('sender');
    await flushLookups();
    source.updateVersion('sender', null);
    await flushLookups();
    expect(source.itemFor('sender').value, 'equipped');
    source.updateVersion('sender', (itemId: null, version: null));
    await flushLookups();
    expect(calls, 3);
    expect(source.itemFor('sender').value, isNull);
  });

  test('default lookup returns null for each reference', () async {
    final result = await defaultChatBubbleSkinLookup([' original ', 'other']);
    expect(result.keys, [' original ', 'other']);
    expect(result.values.every((item) => item.itemId == null), isTrue);
    final source = ChatBubbleSkinSource();
    addTearDown(source.dispose);
    source.enter(' original ');
    await flushLookups();
    expect(source.itemFor(' original ').value, isNull);
  });
}
