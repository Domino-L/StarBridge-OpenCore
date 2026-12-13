import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'marketplace_chat_activity.dart';
import 'marketplace_chat_exposure.dart';
import 'marketplace_port.dart';

/// The lazy list's message content boxes, excluding bubble padding and border.
/// Cached, unlaid-out and route-covered children cannot acknowledge display.
class TradeChatViewport {
  TradeChatViewport({required this.activity, required this.current});
  final TradeChatActivity Function() activity;
  final bool Function() current;
  final _boxes = <_MessageBox>{};
  final _coverage = <int, TradeChatExposureCoverage>{};
  ({int owner, String? reference})? _scope;
  bool _scheduled = false, _disposed = false;

  void schedule() {
    if (_disposed || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed || !current() || !activity().visible()) return;
      final scope = (
        owner: activity().unread.owner,
        reference: activity().reference(),
      );
      if (_scope != scope) {
        _scope = scope;
        _coverage.clear();
      }
      final messages = <MarketRow>[];
      for (final box in _boxes) {
        if (!box.attached || !box.hasSize) continue;
        if (box.reference != activity().reference() ||
            box.accountRevision != activity().unread.owner) {
          continue;
        }
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (viewport == null) continue;
        final rect = MatrixUtils.transformRect(
          box.getTransformTo(viewport),
          Offset.zero & box.size,
        );
        final id = box.message['id'];
        final seen = id is int && id > 0
            ? _coverage.putIfAbsent(id, TradeChatExposureCoverage.new)
            : TradeChatExposureCoverage();
        if (seen.visible(rect, viewport.paintBounds)) {
          messages.add(box.message);
        }
      }
      activity().captureRender(messages)();
    });
  }

  static bool contentVisible(Rect content, Rect clip) {
    if (content.isEmpty || !content.overlaps(clip)) return false;
    final visible = content.intersect(clip);
    return visible.width * visible.height >=
        content.width * content.height * TradeChatExposureCoverage.threshold;
  }

  void dispose() {
    _disposed = true;
    _boxes.clear();
    _coverage.clear();
  }
}

class TradeChatMessageExposure extends SingleChildRenderObjectWidget {
  const TradeChatMessageExposure({
    required this.viewport,
    required this.message,
    required super.child,
    super.key,
  });
  final TradeChatViewport viewport;
  final MarketRow message;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MessageBox(viewport, message);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _MessageBox)
      ..message = message
      ..reference = viewport.activity().reference()
      ..accountRevision = viewport.activity().unread.owner;
    viewport.schedule();
  }
}

class _MessageBox extends RenderProxyBox {
  _MessageBox(this.viewport, this.message)
    : reference = viewport.activity().reference(),
      accountRevision = viewport.activity().unread.owner;
  final TradeChatViewport viewport;
  MarketRow message;
  String? reference;
  int accountRevision;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    viewport._boxes.add(this);
    viewport.schedule();
  }

  @override
  void detach() {
    viewport._boxes.remove(this);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    viewport.schedule();
  }
}
