import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_shortcuts.dart';

class _Probe extends StatefulWidget {
  const _Probe({required this.read, required this.changed});
  final Future<Set<String>> Function() read;
  final Listenable changed;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with KeyBindingsShortcuts {
  @override
  void initState() {
    super.initState();
    watchShortcuts(widget.read, widget.changed);
  }

  @override
  Widget build(BuildContext context) => Text(
    (shortcuts.toList()..sort()).join(','),
    textDirection: TextDirection.ltr,
  );
}

void main() {
  testWidgets('the shortcuts are read again when the settings change (D74)', (
    tester,
  ) async {
    var rally = {'Alt+8', 'Alt+0'};
    final changed = ValueNotifier(0);
    var reads = 0;
    await tester.pumpWidget(
      _Probe(
        read: () async {
          reads++;
          return {'Alt+M', ...rally};
        },
        changed: changed,
      ),
    );
    await tester.pump();
    expect(find.text('Alt+0,Alt+8,Alt+M'), findsOneWidget);

    rally = {'Ctrl+Alt+8', 'Ctrl+Alt+0'};
    changed.value++;
    await tester
        .pump(); // the read is async: its answer lands on the next frame
    await tester.pump();
    expect(find.text('Alt+M,Ctrl+Alt+0,Ctrl+Alt+8'), findsOneWidget);
    expect(reads, 2);

    await tester.pumpWidget(const SizedBox());
    changed.value++;
    await tester.pump();
    expect(reads, 2, reason: 'a closed page stops listening');
  });
}
