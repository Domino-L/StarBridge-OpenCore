import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Samples one window-sized image from the actual position of each layer.
class ActivityWindowArtwork extends SingleChildRenderObjectWidget {
  const ActivityWindowArtwork({required super.child, super.key});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderActivityWindowArtwork(_windowSize(context));

  @override
  void updateRenderObject(
    BuildContext context,
    RenderActivityWindowArtwork renderObject,
  ) {
    renderObject.viewport = _windowSize(context);
  }

  Size _windowSize(BuildContext context) {
    final view = View.of(context);
    return view.physicalSize / view.devicePixelRatio;
  }
}

class RenderActivityWindowArtwork extends RenderProxyBox {
  RenderActivityWindowArtwork(this._viewport);
  Size _viewport;

  set viewport(Size value) {
    if (_viewport == value) return;
    _viewport = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    child?.layout(BoxConstraints.tight(_viewport));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child case final image?) {
      context.paintChild(image, offset - localToGlobal(Offset.zero));
    }
  }
}
