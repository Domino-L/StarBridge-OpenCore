import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/chat_reply_widgets.dart';

/// Lay out the label like the adjacent bodySmall text, while retaining the
/// normal chat action's focus, activation source and accessible button.
class OutgoingMessageLink extends StatelessWidget {
  const OutgoingMessageLink(
    this.label,
    this.onTap,
    this.controlKey, {
    super.key,
  });

  final String label;
  final VoidCallback? onTap;
  final Key controlKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final style = Theme.of(context).textTheme.bodySmall!.copyWith(
      inherit: false,
      color: onTap == null ? colors.textDisabled : colors.accent,
      decoration: TextDecoration.underline,
    );
    return _LinkLayout(
      span: TextSpan(text: label, style: style),
      scaler: MediaQuery.textScalerOf(context),
      direction: Directionality.of(context),
      child: chatInlineAction(
        controlKey: controlKey,
        onTap: onTap,
        nativeStyle: const ButtonStyle(
          padding: WidgetStatePropertyAll(EdgeInsets.zero),
          minimumSize: WidgetStatePropertyAll(Size.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
        ),
        child: Text(label, style: style, textAlign: TextAlign.center),
      ),
    );
  }
}

/// Wrap and Align only hit-test within their own line. Route hits from the
/// bubble to the actual controls as well, including their transparent edges.
class OutgoingLinkTargets extends SingleChildRenderObjectWidget {
  const OutgoingLinkTargets({required super.child, super.key});

  @override
  RenderObject createRenderObject(BuildContext context) => _Targets();
}

class _Targets extends RenderProxyBox {
  final links = <_LinkBox>{};

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    // Where expanded targets meet, prefer the nearest visible label.
    var distance = double.infinity;
    RenderBox? target;
    var offset = Offset.zero;
    for (final link in links) {
      final button = link.child!;
      final origin = button.localToGlobal(Offset.zero, ancestor: this);
      final rect = origin & button.size;
      if (!rect.contains(position)) continue;
      final label = Rect.fromCenter(
        center: rect.center,
        width: link.size.width,
        height: link.size.height,
      );
      final dx = math.max(
        0.0,
        (position.dx - label.center.dx).abs() - label.width / 2,
      );
      final dy = math.max(
        0.0,
        (position.dy - label.center.dy).abs() - label.height / 2,
      );
      final delta = dx * dx + dy * dy;
      if (delta < distance) {
        distance = delta;
        target = button;
        offset = origin;
      }
    }
    if (target != null &&
        result.addWithPaintOffset(
          offset: offset,
          position: position,
          hitTest: (result, local) => target!.hitTest(result, position: local),
        )) {
      return true;
    }
    return super.hitTestChildren(result, position: position);
  }
}

class _LinkLayout extends SingleChildRenderObjectWidget {
  const _LinkLayout({
    required this.span,
    required this.scaler,
    required this.direction,
    required super.child,
  });

  final TextSpan span;
  final TextScaler scaler;
  final TextDirection direction;

  @override
  _LinkBox createRenderObject(BuildContext context) =>
      _LinkBox()..configure(span, scaler, direction);

  @override
  void updateRenderObject(BuildContext context, _LinkBox renderObject) =>
      renderObject.configure(span, scaler, direction);
}

class _LinkBox extends RenderShiftedBox {
  _LinkBox() : super(null);
  final _label = TextPainter();
  _Targets? _targets;

  void configure(TextSpan span, TextScaler scaler, TextDirection direction) {
    _label
      ..text = span
      ..textScaler = scaler
      ..textDirection = direction;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var node = parent; node != null; node = node.parent) {
      if (node is _Targets) {
        _targets = node..links.add(this);
        break;
      }
    }
  }

  @override
  void detach() {
    _targets?.links.remove(this);
    _targets = null;
    super.detach();
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    _label.layout();
    return _label.maxIntrinsicWidth;
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    _label.layout();
    return _label.minIntrinsicWidth;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    _label.layout(maxWidth: constraints.maxWidth);
    return constraints.constrain(_label.size);
  }

  @override
  void performLayout() {
    size = computeDryLayout(constraints);
    final hit = Size(math.max(64, size.width), math.max(44, size.height));
    child!.layout(BoxConstraints.tight(hit));
    (child!.parentData! as BoxParentData).offset = Offset(
      (size.width - hit.width) / 2,
      (size.height - hit.height) / 2,
    );
  }
}
