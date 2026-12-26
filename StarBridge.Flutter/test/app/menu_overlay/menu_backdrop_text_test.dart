import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_backdrop_text.dart';

/// D1052 甲: menu text beneath a see-through window reports where it is so
/// the window can back it. The reports arrive after the frame, so they must
/// follow a moved block and stop once the menu has closed.
void main() {
  Widget block(MenuBackdropTextRegistry registry, Offset at) => Directionality(
    textDirection: TextDirection.ltr,
    child: MenuBackdropTextScope(
      registry: registry,
      child: Stack(
        children: [
          Positioned(
            left: at.dx,
            top: at.dy,
            width: 120,
            height: 30,
            child: const MenuBackdropText(child: SizedBox.expand()),
          ),
        ],
      ),
    ),
  );

  testWidgets('a text block reports its rect and follows a move', (
    tester,
  ) async {
    final registry = MenuBackdropTextRegistry();
    addTearDown(registry.dispose);
    await tester.pumpWidget(block(registry, const Offset(10, 20)));
    await tester.pump();
    expect(registry.rects, [const Rect.fromLTWH(10, 20, 120, 30)]);

    await tester.pumpWidget(block(registry, const Offset(200, 140)));
    await tester.pump();
    expect(registry.rects, [const Rect.fromLTWH(200, 140, 120, 30)]);
  });

  testWidgets('a removed block withdraws its rect', (tester) async {
    final registry = MenuBackdropTextRegistry();
    addTearDown(registry.dispose);
    await tester.pumpWidget(block(registry, const Offset(10, 20)));
    await tester.pump();
    expect(registry.rects, hasLength(1));

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MenuBackdropTextScope(
          registry: registry,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump();
    expect(registry.rects, isEmpty);
  });

  testWidgets('no report reaches the registry after the menu has closed', (
    tester,
  ) async {
    final registry = MenuBackdropTextRegistry();
    var notified = 0;
    registry.addListener(() => notified++);
    await tester.pumpWidget(
      _MenuHost(
        registry: registry,
        child: block(registry, const Offset(10, 20)),
      ),
    );
    await tester.pump();
    final before = notified;

    // The menu closes: like the menu preview, the host disposes the registry
    // while the tree goes, before the blocks' post-frame withdrawals run.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(notified, before);
    expect(() => registry.report(Object(), Rect.zero), returnsNormally);
  });
}

class _MenuHost extends StatefulWidget {
  const _MenuHost({required this.registry, required this.child});
  final MenuBackdropTextRegistry registry;
  final Widget child;
  @override
  State<_MenuHost> createState() => _MenuHostState();
}

class _MenuHostState extends State<_MenuHost> {
  @override
  void dispose() {
    widget.registry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
