import 'package:flutter/material.dart';

import '../../design_system/scrolling/starbridge_edge_scroll.dart';

/// The same editor can live in the settings workspace or in a standalone dialog.
/// Embedded editors must delegate leaving to the workspace's draft guard.
class CommunityEditorSurface extends StatelessWidget {
  const CommunityEditorSurface({
    required this.embedded,
    required this.child,
    this.insetPadding = const EdgeInsets.all(20),
    super.key,
  });
  final bool embedded;
  final Widget child;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) => embedded
      ? SizedBox.expand(child: child)
      : Dialog(insetPadding: insetPadding, child: child);
}

class CommunityEditorAlertSurface extends StatelessWidget {
  const CommunityEditorAlertSurface({
    required this.embedded,
    required this.title,
    required this.content,
    required this.actions,
    this.edgeScroll = false,
    super.key,
  });
  final bool embedded;
  final Widget? title;
  final Widget content;
  final List<Widget> actions;

  /// The content takes over the end padding (see [StarBridgeEdgeScroll]) so
  /// its scroll views put their scrollbars on the surface edge.
  final bool edgeScroll;

  @override
  Widget build(BuildContext context) => embedded
      ? Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            20,
            20,
            edgeScroll ? 0 : 20,
            20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null) ...[
                _inset(
                  DefaultTextStyle.merge(
                    style: Theme.of(context).textTheme.titleLarge,
                    child: title!,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Expanded(child: _scope(20, content)),
              _inset(const Divider(height: 24)),
              _inset(Wrap(spacing: 8, runSpacing: 8, children: actions)),
            ],
          ),
        )
      : AlertDialog(
          title: title,
          contentPadding: edgeScroll
              ? StarBridgeEdgeScroll.dialogContentPadding
              : null,
          content: _scope(StarBridgeEdgeScroll.dialogEnd, content),
          actions: actions,
        );

  Widget _inset(Widget child) => edgeScroll
      ? Padding(
          padding: const EdgeInsetsDirectional.only(end: 20),
          child: child,
        )
      : child;

  Widget _scope(double end, Widget child) =>
      edgeScroll ? StarBridgeEdgeScroll(end: end, child: child) : child;
}
