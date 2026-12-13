import 'package:flutter/rendering.dart';

/// Actual content pixels, in message-local coordinates, counted at most once.
/// Only content that cannot reach half in one frame uses cumulative exposure.
class TradeChatExposureCoverage {
  static const threshold = .5;
  Size? _contentSize, _viewportSize;
  final _regions = <Rect>[];

  bool visible(Rect content, Rect clip) {
    if (_contentSize != content.size || _viewportSize != clip.size) {
      _contentSize = content.size;
      _viewportSize = clip.size;
      _regions.clear();
    }
    if (content.isEmpty || clip.isEmpty || !content.overlaps(clip)) {
      return false;
    }
    final area = content.width * content.height;
    final shown = content.intersect(clip);
    if (shown.width * shown.height >= area * threshold) return true;
    final maxWidth = content.width < clip.width ? content.width : clip.width;
    final maxHeight = content.height < clip.height
        ? content.height
        : clip.height;
    if (maxWidth * maxHeight >= area * threshold) return false;

    var added = [shown.shift(-content.topLeft)];
    for (final region in _regions) {
      added = [for (final rect in added) ..._subtract(rect, region)];
      if (added.isEmpty) break;
    }
    _regions.addAll(added);
    return _regions.fold<double>(0, (sum, r) => sum + r.width * r.height) >=
        area * threshold;
  }

  // Keep a disjoint union, including partial horizontal clips. Repainting or
  // reversing the scroll direction cannot count the same interval twice.
  Iterable<Rect> _subtract(Rect rect, Rect covered) sync* {
    if (!rect.overlaps(covered)) {
      yield rect;
      return;
    }
    final cut = rect.intersect(covered);
    for (final piece in [
      Rect.fromLTRB(rect.left, rect.top, rect.right, cut.top),
      Rect.fromLTRB(rect.left, cut.bottom, rect.right, rect.bottom),
      Rect.fromLTRB(rect.left, cut.top, cut.left, cut.bottom),
      Rect.fromLTRB(cut.right, cut.top, rect.right, cut.bottom),
    ]) {
      if (!piece.isEmpty) yield piece;
    }
  }
}
