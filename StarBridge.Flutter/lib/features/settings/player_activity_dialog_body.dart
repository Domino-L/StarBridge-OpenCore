import 'dart:async';

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../common/dialog_fixed_feedback.dart';

class PlayerActivityDialogBody extends StatefulWidget {
  const PlayerActivityDialogBody({
    required this.form,
    required this.feedback,
    required this.feedbackCompletion,
    required this.feedbackScrollDuration,
    required this.footer,
    super.key,
  });

  final Widget form;
  final Widget? feedback;
  final int feedbackCompletion;
  final Duration feedbackScrollDuration;
  final Widget footer;

  @override
  State<PlayerActivityDialogBody> createState() =>
      _PlayerActivityDialogBodyState();
}

class _PlayerActivityDialogBodyState extends State<PlayerActivityDialogBody> {
  final _feedbackKey = GlobalKey();
  late final _outerScroll = ScrollController(
    onAttach: (position) =>
        position.isScrollingNotifier.addListener(_onOuterScrollActivityChanged),
    onDetach: (position) => position.isScrollingNotifier.removeListener(
      _onOuterScrollActivityChanged,
    ),
  );
  final _pressedPointers = <int>{};
  int _previousFeedbackCompletion = 0;
  bool _wasWholeDialogScrollable = false;
  bool _feedbackRevealPending = false;

  @override
  void dispose() {
    _feedbackRevealPending = false;
    _pressedPointers.clear();
    for (final position in _outerScroll.positions) {
      position.isScrollingNotifier.removeListener(
        _onOuterScrollActivityChanged,
      );
    }
    _outerScroll.dispose();
    super.dispose();
  }

  void _onOuterScrollActivityChanged() {
    if (!mounted ||
        !_feedbackRevealPending ||
        _pressedPointers.isNotEmpty ||
        !_outerScroll.hasClients ||
        _outerScroll.position.isScrollingNotifier.value) {
      return;
    }
    final binding = WidgetsBinding.instance;
    // Feedback and scroll metrics may both change before the next layout.
    binding.addPostFrameCallback(_revealFeedbackAfterLayout);
    binding.ensureVisualUpdate();
  }

  void _onPointerReleased(PointerEvent event) {
    _pressedPointers.remove(event.pointer);
    _onOuterScrollActivityChanged();
  }

  void _revealFeedbackAfterLayout(Duration _) {
    if (!mounted || !_outerScroll.hasClients) return;
    final position = _outerScroll.position;
    final wholeDialogScrollable =
        position.maxScrollExtent - position.minScrollExtent >
        precisionErrorTolerance;
    final enteredWholeDialogScroll =
        wholeDialogScrollable && !_wasWholeDialogScrollable;
    final feedbackCompleted =
        widget.feedbackCompletion != _previousFeedbackCompletion;
    _wasWholeDialogScrollable = wholeDialogScrollable;
    _previousFeedbackCompletion = widget.feedbackCompletion;
    if (!wholeDialogScrollable || widget.feedback == null) {
      _feedbackRevealPending = false;
      return;
    }
    if (enteredWholeDialogScroll || feedbackCompleted) {
      _feedbackRevealPending = true;
    }
    if (!_feedbackRevealPending ||
        _pressedPointers.isNotEmpty ||
        position.isScrollingNotifier.value) {
      return;
    }
    _feedbackRevealPending = false;

    final feedback = _feedbackKey.currentContext?.findRenderObject();
    if (feedback == null) return;
    final viewport = RenderAbstractViewport.of(feedback);
    final leading = viewport.getOffsetToReveal(feedback, 0).offset;
    final trailing = viewport.getOffsetToReveal(feedback, 1).offset;
    if (leading >= position.pixels - precisionErrorTolerance &&
        trailing <= position.pixels + precisionErrorTolerance) {
      return;
    }
    unawaited(
      position.ensureVisible(
        feedback,
        alignment: trailing > position.pixels ? 1 : 0,
        duration: widget.feedbackScrollDuration,
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      WidgetsBinding.instance.addPostFrameCallback(_revealFeedbackAfterLayout);
      return Listener(
        onPointerDown: (event) => _pressedPointers.add(event.pointer),
        onPointerUp: _onPointerReleased,
        onPointerCancel: _onPointerReleased,
        child: ListView(
          controller: _outerScroll,
          primary: false,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            _PlayerActivityDialogSlots(
              viewportHeight: constraints.maxHeight,
              form: SingleChildScrollView(primary: false, child: widget.form),
              bottom: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.feedback case final feedback?)
                    DialogFixedFeedback(
                      key: _feedbackKey,
                      availableHeight: constraints.maxHeight,
                      child: feedback,
                    ),
                  widget.footer,
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _PlayerActivityDialogSlots extends MultiChildRenderObjectWidget {
  _PlayerActivityDialogSlots({
    required this.viewportHeight,
    required Widget form,
    required Widget bottom,
  }) : super(children: [form, bottom]);

  final double viewportHeight;

  @override
  _RenderPlayerActivityDialogSlots createRenderObject(BuildContext context) =>
      _RenderPlayerActivityDialogSlots(viewportHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPlayerActivityDialogSlots renderObject,
  ) => renderObject.viewportHeight = viewportHeight;
}

class _PlayerActivitySlotData extends ContainerBoxParentData<RenderBox> {}

class _RenderPlayerActivityDialogSlots extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PlayerActivitySlotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PlayerActivitySlotData> {
  _RenderPlayerActivityDialogSlots(this._viewportHeight);

  double _viewportHeight;

  set viewportHeight(double value) {
    if (_viewportHeight == value) return;
    _viewportHeight = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PlayerActivitySlotData) {
      child.parentData = _PlayerActivitySlotData();
    }
  }

  @override
  void performLayout() {
    const minimumFormHeight = 120.0;
    final form = firstChild!;
    final bottom = lastChild!;
    final width = BoxConstraints.tightFor(width: constraints.maxWidth);
    bottom.layout(width, parentUsesSize: true);
    final formHeight = _viewportHeight - bottom.size.height;
    // If fixed feedback and actions leave too little room for a field,
    // let the outer viewport scroll the form, feedback and actions together.
    form.layout(
      formHeight < minimumFormHeight
          ? width
          : width.copyWith(maxHeight: formHeight),
      parentUsesSize: true,
    );
    (bottom.parentData! as _PlayerActivitySlotData).offset = Offset(
      0,
      form.size.height,
    );
    size = constraints.constrain(
      Size(constraints.maxWidth, form.size.height + bottom.size.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
