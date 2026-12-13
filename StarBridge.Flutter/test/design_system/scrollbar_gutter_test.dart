import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_edge_scroll.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';

import '../features/friends/social_layout_test.dart' show app;

// User 11-27: "很多地方的滚动条都太靠左了，会挡东西". Material only builds
// desktop scrollbars on desktop platforms, so these run as Windows.
final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

Widget _host(Widget child, {double width = 400}) => app(
  ScrollConfiguration(
    behavior: const StarBridgeScrollBehavior(),
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: width, height: 300, child: child),
    ),
  ),
);

Widget _rows(int count) => ListView(
  key: const Key('list'),
  children: [
    for (var i = 0; i < count; i++)
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Text('余额 2,235', key: Key('row-$i')),
      ),
  ],
);

Future<void> _pump(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.pumpAndSettle();
}

double _lane(WidgetTester tester) =>
    starBridgeScrollbarGutter(tester.element(find.byKey(const Key('list'))));

void main() {
  testWidgets('end-aligned text stays left of the scrollbar lane', (
    tester,
  ) async {
    await _pump(tester, _host(_rows(40)));
    final lane = _lane(tester);
    expect(lane, greaterThan(0));
    final text = tester.getRect(find.byKey(const Key('row-0')));
    expect(text.right, lessThanOrEqualTo(400 - lane));
    final thumb = find.byType(Scrollbar);
    expect(thumb, findsOneWidget);
    expect(tester.getRect(thumb).right, 400);
  }, variant: _desktop);

  testWidgets('the lane is kept when the content cannot scroll', (
    tester,
  ) async {
    await _pump(tester, _host(_rows(2)));
    final text = tester.getRect(find.byKey(const Key('row-0')));
    expect(text.right, 400 - _lane(tester));
  }, variant: _desktop);

  testWidgets('horizontal lists and lists without user scrolling get no lane', (
    tester,
  ) async {
    await _pump(
      tester,
      _host(
        Column(
          children: [
            SizedBox(
              height: 40,
              child: ListView(
                key: const Key('horizontal'),
                scrollDirection: Axis.horizontal,
                children: const [SizedBox(width: 900, height: 40)],
              ),
            ),
            Expanded(
              child: ListView(
                physics: const NeverScrollableScrollPhysics(),
                children: const [
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text('fixed', key: Key('fixed')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    expect(tester.getRect(find.byKey(const Key('fixed'))).right, 400);
    expect(tester.getSize(find.byKey(const Key('horizontal'))).height, 40);
  }, variant: _desktop);

  testWidgets('scrollbars: false keeps the full width', (tester) async {
    await _pump(
      tester,
      _host(
        Builder(
          builder: (context) => ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: _rows(40),
          ),
        ),
      ),
    );
    expect(tester.getRect(find.byKey(const Key('row-0'))).right, 400);
  }, variant: _desktop);

  testWidgets('mobile platforms keep the full width', (tester) async {
    await _pump(tester, _host(_rows(40)));
    expect(tester.getRect(find.byKey(const Key('row-0'))).right, 400);
  });

  testWidgets('right-to-left puts the lane on the left', (tester) async {
    await _pump(
      tester,
      _host(Directionality(textDirection: TextDirection.rtl, child: _rows(40))),
    );
    final text = tester.getRect(find.byKey(const Key('row-0')));
    expect(text.left, greaterThanOrEqualTo(_lane(tester)));
  }, variant: _desktop);

  testWidgets('an edge scope hands the end padding to its scroll view', (
    tester,
  ) async {
    await _pump(
      tester,
      _host(
        StarBridgeEdgeScroll(
          end: 24,
          child: Builder(
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: StarBridgeEdgeScroll.insetChildren([
                const Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text('title', key: Key('title')),
                ),
                Expanded(
                  child: Builder(
                    builder: (context) => ListView(
                      key: const Key('list'),
                      padding: StarBridgeEdgeScroll.padding(context),
                      children: const [
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text('余额 2,235', key: Key('row')),
                        ),
                        SizedBox(height: 900),
                      ],
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    // Both keep the old 24 end padding; the scrollbar sits on the edge.
    expect(tester.getRect(find.byKey(const Key('title'))).right, 376);
    expect(tester.getRect(find.byKey(const Key('row'))).right, 376);
    expect(tester.getRect(find.byType(Scrollbar)).right, 400);
  }, variant: _desktop);

  testWidgets('a wheel over the lane scrolls the content', (tester) async {
    await _pump(tester, _host(_rows(80)));
    final lane = _lane(tester);
    final list = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(list.position.pixels, 0);
    // Review P3 (11-27): the lane sits outside the scroll view.
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: Offset(400 - lane / 2, 150),
        scrollDelta: const Offset(0, 120),
        timeStamp: const Duration(seconds: 1),
      ),
    );
    await tester.pumpAndSettle();
    expect(list.position.pixels, greaterThan(0));
    final moved = list.position.pixels;
    // A wheel over the content still scrolls once, not twice.
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(100, 150),
        scrollDelta: Offset(0, 120),
        timeStamp: Duration(seconds: 3),
      ),
    );
    await tester.pumpAndSettle();
    expect(list.position.pixels - moved, closeTo(moved, .5));
  }, variant: _desktop);
}
