import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Finder inside(Finder area, Finder target) =>
    find.descendant(of: area, matching: target);

Future<void> reveal(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pump();
}

Future<void> expectPaintedText(
  WidgetTester tester,
  Finder area,
  String value, {
  String? visiblePrefix,
  int? lineLimit,
  bool singleLine = false,
}) async {
  final target = inside(
    area,
    find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText().contains(value),
    ),
  ).first;
  await reveal(tester, target);
  final paragraph = tester.renderObject<RenderParagraph>(target);
  final plain = paragraph.text.toPlainText();
  final start = plain.indexOf(value);
  final visible = visiblePrefix ?? value;
  final bounds = tester.getRect(area).inflate(.5);

  void expectInsideClips(Rect ink) =>
      expectInsideAllClips(paragraph, ink, bounds, value);

  if (visiblePrefix != null) {
    expect(paragraph.maxLines, lineLimit);
    expect(paragraph.overflow, TextOverflow.ellipsis);
    expect(paragraph.didExceedMaxLines, isTrue);
    // The full paragraph box includes the ellipsis, which has no source index.
    expectInsideClips(paragraph.paintBounds.deflate(.1));
  }
  if (visiblePrefix == null) {
    // Nothing may be cut off by the paragraph itself (line limit or height).
    expect(paragraph.didExceedMaxLines, isFalse, reason: '$value is truncated');
  }
  if (singleLine) {
    expect(paragraph.maxLines, 1);
    expect(paragraph.softWrap, isFalse);
    expect(paragraph.didExceedMaxLines, isFalse);
  }
  for (var i = start; i < start + visible.length; i++) {
    if (plain[i].trim().isEmpty) continue;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    expect(boxes, isNotEmpty, reason: '$value, glyph ${i - start}');
    for (final box in boxes) {
      expectInsideClips(box.toRect().deflate(.1));
    }
  }
}

Finder buttonFor(Finder label) => find
    .ancestor(
      of: label,
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    )
    .first;

Future<void> expectReachable(WidgetTester tester, Finder button) async {
  await reveal(tester, button);
  expect(button.hitTestable(), findsOneWidget);
  final widget = tester.widget(button);
  switch (widget) {
    case ButtonStyleButton():
      expect(widget.onPressed, isNotNull);
    case Switch():
      expect(widget.onChanged, isNotNull);
    case TextField():
      expect(widget.enabled, isNot(false));
      expect(widget.readOnly, isFalse);
    default:
      fail('Unsupported interactive control: ${widget.runtimeType}');
  }
}

/// Every corner of [ink] (in [box] coordinates) is inside [box] itself, inside
/// [bounds] and inside every ancestor paint clip or clip path.
void expectInsideAllClips(RenderBox box, Rect ink, Rect bounds, String value) {
  // Glyph boxes may poke above or below a tight line height without being cut,
  // so the own-box check uses the glyph centre: a line pushed out of the box by
  // too little height, or a glyph pushed sideways out of it, still fails.
  expect(
    (Offset.zero & box.size).inflate(.5).contains(ink.center),
    isTrue,
    reason: '$value is cut by its own box',
  );
  for (final point in [
    ink.topLeft,
    ink.topRight,
    ink.bottomLeft,
    ink.bottomRight,
  ]) {
    final global = box.localToGlobal(point);
    expect(bounds.contains(global), isTrue, reason: value);
    RenderObject child = box;
    for (
      RenderObject? ancestor = child.parent;
      ancestor != null;
      ancestor = child.parent
    ) {
      final paintClip = ancestor.describeApproximatePaintClip(child);
      if (ancestor is RenderBox) {
        final local = ancestor.globalToLocal(global);
        if (paintClip != null) {
          expect(
            paintClip.inflate(.5).contains(local),
            isTrue,
            reason: '$value is clipped by ${ancestor.runtimeType}',
          );
        }
        final path = switch (ancestor) {
          RenderClipPath(clipBehavior: final clip, :final clipper)
              when clip != Clip.none =>
            clipper?.getClip(ancestor.size),
          RenderPhysicalShape(clipBehavior: final clip, :final clipper)
              when clip != Clip.none =>
            clipper?.getClip(ancestor.size),
          _ => null,
        };
        if (path != null) {
          expect(
            path.contains(local),
            isTrue,
            reason: '$value crosses a clip path',
          );
        }
      }
      child = ancestor;
    }
  }
}

/// The text typed into [field] is drawn: every glyph is fully inside the field
/// vertically, and the start of the text is inside every clip (a long value may
/// scroll sideways inside the field, which is how single-line inputs behave).
Future<void> expectFieldText(
  WidgetTester tester,
  Finder field,
  Finder area,
) async {
  final editable = inside(field, find.byType(EditableText));
  await reveal(tester, editable);
  final render = tester.state<EditableTextState>(editable).renderEditable;
  final text = render.text?.toPlainText() ?? '';
  expect(text, isNotEmpty);
  final boxes = render.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  expect(boxes, isNotEmpty);
  for (final box in boxes) {
    expect(
      box.top >= -.5 && box.bottom <= render.size.height + .5,
      isTrue,
      reason: 'field text is cut vertically',
    );
  }
  final first = render.getBoxesForSelection(
    const TextSelection(baseOffset: 0, extentOffset: 1),
  );
  expectInsideAllClips(
    render,
    first.first.toRect().deflate(.1),
    tester.getRect(area).inflate(.5),
    'field text',
  );
}
