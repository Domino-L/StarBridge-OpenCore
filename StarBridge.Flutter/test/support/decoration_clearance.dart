import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_top_bar.dart';
import 'package:starbridge_flutter/design_system/appearance/frame_backing.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/surface_print.dart';
import 'package:starbridge_flutter/design_system/appearance/user_backdrop.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

/// Both edges of the foreground stroke must coincide with the reserved band.
void expectGradientFrameDecorationClearance(
  WidgetTester tester, {
  required Finder frame,
  required Finder art,
  required double borderWidth,
}) {
  final box = tester.getRect(frame);
  expect(tester.getRect(art), box.deflate(borderWidth));
  final render = tester.renderObject<RenderCustomPaint>(frame);
  expect(render.painter, isNull);
  final canvas = TestRecordingCanvas();
  render.foregroundPainter!.paint(canvas, box.size);
  final call = canvas.invocations.single.invocation;
  expect(call.memberName, #drawRect);
  final rect = call.positionalArguments.first as Rect;
  final paint = call.positionalArguments.last as Paint;
  expect(paint.style, PaintingStyle.stroke);
  expect(paint.shader, isNotNull);
  expect(paint.maskFilter, isNull);
  final bounds = Offset.zero & box.size;
  expect(rect.inflate(paint.strokeWidth / 2), bounds);
  expect(rect.deflate(paint.strokeWidth / 2), bounds.deflate(borderWidth));
}

/// A bubble plate must paint before both labels. The only foreground effect
/// allowed during entry is confined to the body and must leave at rest.
void expectBubbleDecorationClearance(
  WidgetTester tester, {
  required Finder body,
  required Finder timestamp,
  required bool entering,
}) {
  final plate = find.ancestor(of: body, matching: find.byType(CustomPaint));
  expect(plate, findsNWidgets(3));
  for (final element in plate.evaluate()) {
    final paint = element.findRenderObject()! as RenderCustomPaint;
    expect(paint.painter, isNotNull);
    expect(paint.foregroundPainter, isNull);
    expect(
      find.descendant(of: find.byWidget(element.widget), matching: timestamp),
      findsOneWidget,
    );
  }
  final overlay = find.descendant(
    of: body,
    matching: find.byWidgetPredicate(
      (w) => w is CustomPaint && w.foregroundPainter != null,
    ),
  );
  expect(overlay, entering ? findsOneWidget : findsNothing);
  if (entering) {
    expect(tester.getRect(overlay), tester.getRect(body));
    expect(
      tester.getRect(overlay).bottom,
      lessThan(tester.getRect(timestamp).top),
    );
  }
}

/// Lines drawn over a card must stay inside it, clear of all its [content],
/// and never take a click.
void expectLineDecorationClearance(
  WidgetTester tester, {
  required Finder card,
  required Finder content,
}) {
  final render = tester.renderObject<RenderCustomPaint>(card);
  expect(render.painter, isNull);
  final painter = render.foregroundPainter!;
  final canvas = TestRecordingCanvas();
  painter.paint(canvas, render.size);
  expect(canvas.invocations, isNotEmpty);
  final origin = tester.getTopLeft(card);
  final kept = [
    for (final element in content.evaluate())
      tester.getRect(find.byElementPredicate((e) => identical(e, element))),
  ];
  expect(kept, isNotEmpty);
  for (final recorded in canvas.invocations) {
    final call = recorded.invocation;
    expect(call.memberName, #drawLine);
    final [from as Offset, to as Offset, pen as Paint] =
        call.positionalArguments;
    final line = Rect.fromPoints(from, to).inflate(pen.strokeWidth / 2);
    final bounds = Offset.zero & render.size;
    expect(bounds.expandToInclude(line), bounds);
    for (final rect in kept) {
      expect(line.shift(origin).overlaps(rect), isFalse, reason: '$line $rect');
    }
  }
  expect(painter.hitTest(render.size.center(Offset.zero)), isNot(isTrue));
}

/// Inline marks occupy their own slot beside the label and above the preview.
void expectInlineDecorationClearance({
  required Rect container,
  required Rect label,
  required Rect mark,
  required Rect preview,
}) {
  expect(mark.isEmpty, isFalse);
  expect(mark.left, greaterThan(label.right));
  expect(mark.contains(Offset(mark.center.dx, label.center.dy)), isTrue);
  final row = label.expandToInclude(mark);
  expect(container.intersect(row), row);
  expect(row.bottom, lessThanOrEqualTo(preview.top));
}

/// G7: inspect a pumped, settled real shell. Render child visitation follows
/// the shell's Stack/Flex paint order, including repaint-boundary subtrees.
/// Foreground painters are included in the decoration subtree's last index.
void expectDecorationClearance(
  WidgetTester tester, {
  required bool backingActive,
}) {
  final chrome = find.byWidgetPredicate(
    (w) => w is ShellTopBar || w is StarBridgeNavigationPane,
  );
  expect(find.byType(ShellTopBar), findsOneWidget);
  expect(find.byType(StarBridgeNavigationPane), findsOneWidget);
  // 整窗的装饰层都在这里列入：节日背景，或用户背景（节日装饰叠在它上面）。
  final layers = find.byWidgetPredicate(
    (w) => w is ShellFrameBackdropLayer || w is UserBackdropLayer,
  );
  expect(layers.evaluate().length, lessThanOrEqualTo(1));
  final decoration = <RenderObject>{};
  final globalDecoration = <RenderObject>{};
  final localDecoration = <Element, Set<RenderObject>>{};
  Element? region(Element element) {
    Element? owner;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is ShellTopBar ||
          ancestor.widget is StarBridgeNavigationPane) {
        owner = ancestor;
        return false;
      }
      return true;
    });
    return owner;
  }

  for (final element in [
    ...layers.evaluate(),
    ...find.byType(SurfacePrint).evaluate(),
  ]) {
    final root = element.findRenderObject()!;
    final target = element.widget is SurfacePrint
        ? localDecoration.putIfAbsent(region(element) ?? element, () => {})
        : globalDecoration;
    void collect(RenderObject node) {
      decoration.add(node);
      target.add(node);
      node.visitChildren(collect);
    }

    collect(root);
    // This proves exclusion at *every* position, rather than sampling a few
    // empty pixels: the whole decoration subtree is gated by IgnorePointer.
    expect(root, isA<RenderIgnorePointer>());
    expect((root as RenderIgnorePointer).ignoring, isTrue);
  }
  final order = <RenderObject, int>{};
  void walk(RenderObject node) {
    order[node] = order.length;
    node.visitChildren(walk);
  }

  walk(tester.binding.renderViews.single);
  int lastDecoration(Element element) =>
      {...globalDecoration, ...?localDecoration[region(element)]}.fold<int>(
        -1,
        (last, node) => (order[node] ?? -1) > last ? order[node]! : last,
      );
  final visible = find.descendant(
    of: chrome,
    matching: find.byElementPredicate((element) {
      final widget = element.widget;
      if (widget is Text || widget is Icon || widget is StarBridgeIcon) {
        return true;
      }
      // Include code-painted control glyphs (for example the sidebar
      // chevrons), independently of their private class names.
      if (widget is! CustomPaint ||
          widget.child != null ||
          widget.painter == null) {
        return false;
      }
      var interactive = false;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is GestureDetector ||
            ancestor.widget is RawGestureDetector) {
          interactive = true;
          return false;
        }
        return true;
      });
      return interactive;
    }),
  );
  var checked = 0;
  for (final element in visible.evaluate()) {
    final box = element.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final viewport =
        Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    if (!rect.overlaps(viewport)) continue;
    checked++;
    final label = '${element.widget.runtimeType}: ${element.widget}';
    expect(order[box], greaterThan(lastDecoration(element)), reason: label);
    if (!backingActive) continue;
    Element? backing;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is FrameBacking) {
        backing = ancestor;
        return false;
      }
      return true;
    });
    expect(backing, isNotNull, reason: 'Missing FrameBacking: $label');
    if (backing == null) continue;
    final painter = backing!.findRenderObject()! as RenderCustomPaint;
    expect(painter.painter, isA<FrameBackingPainter>(), reason: label);
    expect(painter.foregroundPainter, isNull, reason: label);
    expect(painter.painter!.hitTest(Offset.zero), isFalse, reason: label);
    final inNavigation = find
        .ancestor(
          of: find.byElementPredicate((e) => identical(e, element)),
          matching: find.byType(StarBridgeNavigationPane),
        )
        .evaluate()
        .isNotEmpty;
    if (inNavigation) {
      expect((backing!.widget as FrameBacking).role, SurfaceRole.navigation);
    }
  }
  expect(checked, greaterThan(0));

  // Discover recognizers independently of the visual widgets above. This also
  // covers future buttons without maintaining a list of keys or destinations.
  final controls = find.descendant(
    of: chrome,
    matching: find.byWidgetPredicate(
      (w) =>
          w is ShellNavigationItem ||
          (w is GestureDetector &&
              (w.onTap != null ||
                  w.onTapDown != null ||
                  w.onPanStart != null)) ||
          w is RawGestureDetector,
    ),
  );
  var hitChecks = 0;
  for (final element in controls.evaluate()) {
    final box = element.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    expect(
      order[box],
      greaterThan(lastDecoration(element)),
      reason: 'Control painted below decoration: ${element.widget.runtimeType}',
    );
    final point = box.localToGlobal(box.size.center(Offset.zero));
    final result = tester.hitTestOnBinding(point);
    expect(
      result.path.any((entry) => decoration.contains(entry.target)),
      isFalse,
      reason: 'Decoration intercepted ${element.widget.runtimeType} at $point',
    );
    final owned = <RenderObject>{};
    void descendants(RenderObject node) {
      owned.add(node);
      node.visitChildren(descendants);
    }

    descendants(box);
    expect(
      result.path.any((entry) => owned.contains(entry.target)),
      isTrue,
      reason: 'Control missed: ${element.widget.runtimeType} at $point',
    );
    hitChecks++;
  }
  expect(hitChecks, greaterThan(0));
}

// Verdict has no foreground cuts, including during its entrance.
void expectVerdictDecorationClearance(
  WidgetTester tester, {
  required Finder body,
  required Finder timestamp,
}) => expectBubbleDecorationClearance(
  tester,
  body: body,
  timestamp: timestamp,
  entering: false,
);
