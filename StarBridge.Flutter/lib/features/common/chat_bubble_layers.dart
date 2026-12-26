import 'package:flutter/material.dart';

import 'chat_bubble_flow.dart';
import 'chat_bubble_skin.dart';

/// Both layers listen to the existing one-shot entrance and shared flow slot.
class BubbleTimeline extends InheritedWidget {
  const BubbleTimeline({
    required this.entry,
    required this.phase,
    required super.child,
    super.key,
  });
  final Animation<double> entry;
  final ChatBubbleFlowSlot phase;
  static BubbleTimeline? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BubbleTimeline>();
  @override
  bool updateShouldNotify(BubbleTimeline old) =>
      old.phase != phase || old.entry != entry;
}

Widget layeredBubble(
  ChatBubbleSkin skin,
  bool incoming,
  bool first,
  Widget child, {
  bool legacy = false,
}) => Builder(
  builder: (context) {
    final timeline = legacy ? null : BubbleTimeline.of(context);
    final motion = skin.motion!;
    final plate = motion.layers!.plate(
      skin,
      incoming,
      first,
      Theme.of(context).brightness == Brightness.dark,
      timeline?.entry,
      timeline?.phase,
    );
    if (timeline == null) {
      return CustomPaint(
        painter: plate.back,
        child: CustomPaint(painter: plate.surface, child: child),
      );
    }
    final decoration = skin.decoration(mine: !incoming, first: first);
    // Keep the original drawing order. Each animation invalidates only
    // its own boundary, leaving the plate and message display lists intact.
    Widget layer(CustomPainter painter, Widget content) => RepaintBoundary(
      child: CustomPaint(painter: painter, child: content),
    );
    final flow = ChatBubbleFlowPainter(
      phase: timeline.phase,
      color: motion.flowColor ?? motion.sweepColor,
      radius: decoration.borderRadius! as BorderRadius,
      cut: skin.cornerCut,
      shape: motion.flowShape ?? skin.shape,
      layeredPlate: plate.front,
    );
    return layer(
      plate.back,
      layer(plate.surface, layer(flow, RepaintBoundary(child: child))),
    );
  },
);

class LayeredBody extends StatelessWidget {
  const LayeredBody(this.layers, this.body, this.incoming, {super.key});
  final ChatBubbleLayers layers;
  final Widget body;
  final bool incoming;
  @override
  Widget build(BuildContext context) {
    final entry = BubbleTimeline.of(context)!.entry;
    return AnimatedBuilder(
      animation: entry,
      child: body,
      builder: (_, child) => layers.body(child!, incoming, entry.value),
    );
  }
}
