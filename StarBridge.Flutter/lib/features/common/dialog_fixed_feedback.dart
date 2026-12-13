import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Caps a dialog's feedback without consuming the form's scroll viewport.
class DialogFixedFeedback extends StatelessWidget {
  const DialogFixedFeedback({
    required this.availableHeight,
    required this.child,
    super.key,
  });

  final double availableHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: math.min(120, availableHeight * 0.3),
    ),
    child: ListView(
      primary: false,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [child],
    ),
  );
}

/// Keeps the form and fixed feedback in separate vertical scroll areas.
class DialogFormWithFeedback extends StatelessWidget {
  const DialogFormWithFeedback({required this.form, this.feedback, super.key});

  final Widget form;
  final Widget? feedback;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(child: SingleChildScrollView(child: form)),
        if (feedback case final feedback?)
          DialogFixedFeedback(
            availableHeight: constraints.maxHeight,
            child: feedback,
          ),
      ],
    ),
  );
}
