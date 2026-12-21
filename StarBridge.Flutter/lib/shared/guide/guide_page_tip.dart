import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'guide_corner_marker.dart';
import 'guide_scope.dart';
import 'guide_windows_notice.dart';

/// Route → tip id. Coming-soon features ("行动") get none.
const guideTipRoutes = {
  '/fleet': 'fleet',
  '/rooms': 'rooms',
  '/marketplace': 'market',
  '/communities': 'communities',
  '/hangar': 'hangar',
  '/overlay': 'overlay',
  '/tools': 'tools',
  '/settings': 'settings',
  '/settings/personalization': 'settings',
  '/settings/data': 'settings',
  '/profile': 'profile',
  '/achievements': 'achievements',
};

/// Wraps a shell destination: records the visit and shows its tip once.
class GuidePageSurface extends StatefulWidget {
  const GuidePageSurface({
    required this.route,
    required this.available,
    required this.child,
    super.key,
  });
  final String route;
  final bool available;
  final Widget child;

  @override
  State<GuidePageSurface> createState() => _GuidePageSurfaceState();
}

class _GuidePageSurfaceState extends State<GuidePageSurface> {
  GuideHub? _hub;
  int? _expandedEpoch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hub = GuideScope.maybeOf(context);
    if (!identical(hub, _hub)) {
      _hub = hub;
      _expandedEpoch = null;
      _visit();
    }
  }

  @override
  void didUpdateWidget(GuidePageSurface old) {
    super.didUpdateWidget(old);
    if (old.route != widget.route || old.available != widget.available) {
      _expandedEpoch = null;
      _visit();
    }
  }

  void _visit() {
    final hub = _hub;
    if (hub == null || !widget.available) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) hub.visit(widget.route);
    });
  }

  @override
  Widget build(BuildContext context) {
    final hub = _hub;
    final tip = guideTipRoutes[widget.route];
    if (hub == null || tip == null || !widget.available) return widget.child;
    final notice = tip == 'notifications' ? hub.windowsNotice : null;
    final inset = context.tokens.space.md;
    return ListenableBuilder(
      listenable: Listenable.merge([
        hub.controller,
        if (notice != null) ...[
          notice.state,
          hub.windowsNoticeRequested,
          hub.windowsNoticeEnabledHere,
        ],
      ]),
      child: widget.child,
      builder: (context, child) {
        final state = hub.controller.value;
        final showTip = state.available && !state.seen.contains('tip.$tip');
        // The Windows-notifications card follows its own rule: shown while
        // off and not yet answered, or right after turning it on here.
        final card =
            notice != null &&
            state.available &&
            guideWindowsNoticeCardVisible(hub);
        // The checklist's "Turn on" brings the card back after the tip.
        final showNotice = card && hub.windowsNoticeRequested.value;
        final stack = Stack(
          fit: StackFit.passthrough,
          children: [
            KeyedSubtree(key: const ValueKey('guide-page-body'), child: child!),
            if (showTip)
              Positioned(
                right: inset,
                bottom: inset,
                child: GuideCornerMarker(
                  tip: tip,
                  open: _expandedEpoch == hub.controller.epoch,
                  compact: MediaQuery.sizeOf(context).width < 720,
                  onActivate: () => setState(() {
                    _expandedEpoch = _expandedEpoch == hub.controller.epoch
                        ? null
                        : hub.controller.epoch;
                  }),
                ),
              ),
            if ((showTip && _expandedEpoch == hub.controller.epoch) ||
                showNotice)
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(inset, inset, inset, inset + 44),
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: GuideCornerCard(
                        tip: tip,
                        hub: hub,
                        notice: card,
                        onDismiss: () {
                          setState(() => _expandedEpoch = null);
                          hub.windowsNoticeRequested.value = false;
                          hub.windowsNoticeEnabledHere.value = false;
                          hub.controller.markSeen('tip.$tip');
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
        // Pin the marker to the page area, not to short content.
        return LayoutBuilder(
          builder: (context, box) => box.hasBoundedWidth && box.hasBoundedHeight
              ? SizedBox(
                  width: box.maxWidth,
                  height: box.maxHeight,
                  child: stack,
                )
              : stack,
        );
      },
    );
  }
}
