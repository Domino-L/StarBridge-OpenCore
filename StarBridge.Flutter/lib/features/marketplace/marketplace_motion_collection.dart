import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/runtime/frame_governor.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'marketplace_change_text.dart';
import 'marketplace_copy.dart';

typedef MarketMotionBuilder<T> = Widget Function(
  BuildContext context,
  List<T> rows,
  MarketMotionRows<T> motion,
);

/// Keeps exiting cards in layout until their fade ends, then animates remaining
/// cards from their old locations. The caller retains the scrollable and its key.
class MarketMotionCollection<T> extends StatefulWidget {
  const MarketMotionCollection({
    required this.rows,
    required this.identity,
    required this.builder,
    this.pending,
    this.replaces,
    this.enterOnReplace,
    this.quiet = false,
    super.key,
  });
  final List<T> rows;
  final Object Function(T) identity;
  final bool Function(T)? pending;
  final Object? Function(T)? replaces;
  final bool Function(T)? enterOnReplace;
  final bool quiet;
  final MarketMotionBuilder<T> builder;

  @override
  State<MarketMotionCollection<T>> createState() =>
      _MarketMotionCollectionState<T>();
}

class MarketMotionRows<T> {
  MarketMotionRows._(this._state);
  final _MarketMotionCollectionState<T> _state;

  Widget wrap(T row, Widget child) {
    final id = _state.widget.identity(row);
    return _state._wrap(
      id,
      child,
      pending: _state.widget.pending?.call(row) == true,
    );
  }

  /// Used for a fixed cell adjacent to the rows, such as 发布挂单.
  Widget fixed(Object id, Widget child) =>
      _state._wrap(id, child, pending: false);

  int? index(Key key, List<T> rows) {
    final index = rows.indexWhere(
      (row) => _state._keys[_state.widget.identity(row)] == key,
    );
    return index < 0 ? null : index;
  }
}

class _MarketMotionCollectionState<T> extends State<MarketMotionCollection<T>> {
  final _anchor = GlobalKey();
  final _keys = <Object, GlobalKey<_MarketMotionItemState>>{};
  final _entering = <Object>{};
  final _exiting = <Object, T>{};
  final _timers = <Object, Timer>{};
  int _layout = 0;
  bool _silent = false;

  @override
  void initState() {
    super.initState();
    lightVisuals().addListener(_framePolicyChanged);
    decorativeMotion().addListener(_framePolicyChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _policyChanged();
  }

  void _framePolicyChanged() {
    if (mounted) setState(_policyChanged);
  }

  void _policyChanged() {
    if ((_exiting.isNotEmpty || _entering.isNotEmpty) &&
        !marketAnimateChanges(context)) {
      _clearTransitions();
      _layout++;
    }
  }

  void _clearTransitions() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _entering.clear();
    _exiting.clear();
  }

  @override
  void didUpdateWidget(MarketMotionCollection<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = {
      for (final row in oldWidget.rows) oldWidget.identity(row): row,
    };
    final next = {for (final row in widget.rows) widget.identity(row): row};
    final removed = previous.keys.where((id) => !next.containsKey(id)).toList();
    final inserted = next.keys
        .where((id) => !previous.containsKey(id))
        .toList();
    // Only a confirmed write can supply the former temporary identifier.
    for (final to in inserted.toList()) {
      final row = next[to] as T;
      final from = widget.replaces?.call(row);
      if (from == null || !removed.remove(from)) continue;
      if (widget.enterOnReplace?.call(row) != true) inserted.remove(to);
      _timers.remove(from)?.cancel();
      _entering.remove(from);
      final key = _keys.remove(from);
      if (key != null) _keys[to] = key;
    }
    // The confirmed row may already be on screen (an earlier read showed it); the explicit
    // mapping still hands the temporary row's state over, without a second entrance.
    var handedOver = 0;
    for (final to in next.keys.where(previous.containsKey).toList()) {
      final from = widget.replaces?.call(next[to] as T);
      if (from == null || from == to || !removed.remove(from)) continue;
      handedOver++;
      _timers.remove(from)?.cancel();
      _entering.remove(from);
      final key = _keys.remove(from);
      if (key == null) continue;
      _timers.remove(to)?.cancel();
      _entering.remove(to);
      _keys[to] = key;
    }
    final changed = next.keys.where((key) {
      final a = previous[key], b = next[key];
      return a != null && (a is Map && b is Map ? !mapEquals(a, b) : a != b);
    }).length;
    // A handed-over temporary row still counts toward the quiet-batch threshold.
    _silent = widget.quiet || removed.length + handedOver + inserted.length + changed > 5;
    if (_silent || !marketAnimateChanges(context)) {
      _clearTransitions();
      if (!listEquals(previous.keys.toList(), next.keys.toList())) _layout++;
      return;
    }
    if (changed > 0 || !listEquals(previous.keys.toList(), next.keys.toList())) {
      _layout++;
    }
    for (final id in removed) {
      _entering.remove(id);
      _exiting[id] = previous[id] as T;
      _timers.remove(id)?.cancel();
      _timers[id] = Timer(_exitDuration(context), () {
        if (!mounted) return;
        setState(() {
          _timers.remove(id);
          _exiting.remove(id);
          _layout++;
        });
      });
    }
    for (final id in inserted) {
      if (_exiting.remove(id) != null) {
        _timers.remove(id)?.cancel();
      } else {
        _entering.add(id);
        _timers[id] = Timer(_enterDuration(context), () {
          _entering.remove(id);
          _timers.remove(id);
        });
      }
    }
  }

  Widget _wrap(Object id, Widget child, {required bool pending}) =>
      _MarketMotionItem(
        key: _keys.putIfAbsent(id, GlobalKey<_MarketMotionItemState>.new),
        anchor: _anchor,
        layout: _layout,
        entering: _entering.contains(id) ? id : null,
        exiting: _exiting.containsKey(id),
        pending: pending,
        still: _silent || widget.quiet,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final seen = <Object>{};
    final rows = widget.rows
        .where((row) => seen.add(widget.identity(row)))
        .toList();
    for (final entry in _exiting.entries) {
      // Keep the old visual slot for the fade, including through consecutive removals.
      final position = _keys[entry.key]?.currentState?._index ?? rows.length;
      rows.insert(position.clamp(0, rows.length), entry.value);
    }
    for (final (index, row) in rows.indexed) {
      _keys[widget.identity(row)]?.currentState?._index = index;
    }
    return MarketStillChanges(
      still: _silent || widget.quiet,
      child: Builder(
        key: _anchor,
        builder: (context) {
          final result = widget.builder(
            context,
            rows,
            MarketMotionRows<T>._(this),
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final active = {
              for (final (index, row) in rows.indexed)
                widget.identity(row): index,
            };
            for (final entry in active.entries) {
              _keys[entry.key]?.currentState?._index = entry.value;
            }
            _keys.removeWhere(
              (id, key) => !active.containsKey(id) && key.currentState == null,
            );
          });
          return result;
        },
      ),
    );
  }

  @override
  void dispose() {
    _clearTransitions();
    lightVisuals().removeListener(_framePolicyChanged);
    decorativeMotion().removeListener(_framePolicyChanged);
    super.dispose();
  }
}

Duration _enterDuration(BuildContext context) {
  final token = context.tokens.motion.surfaceEnter;
  return token == Duration.zero ? token : const Duration(milliseconds: 280);
}

Duration _exitDuration(BuildContext context) {
  final token = context.tokens.motion.surfaceExit;
  return token == Duration.zero ? token : const Duration(milliseconds: 220);
}

class _MarketMotionItem extends StatefulWidget {
  const _MarketMotionItem({
    required super.key,
    required this.anchor,
    required this.layout,
    required this.entering,
    required this.exiting,
    required this.pending,
    required this.still,
    required this.child,
  });
  final GlobalKey anchor;
  final int layout;
  final Object? entering;
  final bool exiting, pending, still;
  final Widget child;

  @override
  State<_MarketMotionItem> createState() => _MarketMotionItemState();
}

class _MarketMotionItemState extends State<_MarketMotionItem>
    with TickerProviderStateMixin {
  final _slot = GlobalKey();
  late final _fade = AnimationController(vsync: this, value: 1);
  late final _move = AnimationController(vsync: this, value: 1);
  Offset? _position;
  Offset _offset = Offset.zero;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.still &&
        marketAnimateChanges(context) &&
        widget.entering != null &&
        _fade.duration == null) {
      _fade.duration = _enterDuration(context);
      _fade.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(_MarketMotionItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.exiting != oldWidget.exiting) {
      _fade.duration = widget.exiting
          ? _exitDuration(context)
          : _enterDuration(context);
      if (widget.exiting) {
        _fade.reverse(from: 1);
      } else {
        _fade.forward();
      }
    } else if (widget.entering != null &&
        widget.entering != oldWidget.entering &&
        !widget.still &&
        marketAnimateChanges(context)) {
      _fade.duration = _enterDuration(context);
      _fade.forward(from: 0);
    }
    if (widget.layout != oldWidget.layout) _measure(move: true);
  }

  void _measure({bool move = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final slot = _slot.currentContext?.findRenderObject();
      final anchor = widget.anchor.currentContext?.findRenderObject();
      if (slot is! RenderBox ||
          anchor is! RenderBox ||
          !slot.attached ||
          !anchor.attached ||
          !slot.hasSize) {
        return;
      }
      var scroll = Offset.zero;
      context.visitAncestorElements((ancestor) {
        if (ancestor == widget.anchor.currentContext) return false;
        if (ancestor is StatefulElement && ancestor.state is ScrollableState) {
          final position = (ancestor.state as ScrollableState).position;
          if (position.hasPixels) {
            final pixels = position.pixels;
            scroll += switch (position.axisDirection) {
              AxisDirection.down => Offset(0, pixels),
              AxisDirection.up => Offset(0, -pixels),
              AxisDirection.right => Offset(pixels, 0),
              AxisDirection.left => Offset(-pixels, 0),
            };
          }
        }
        return true;
      });
      final at = slot.localToGlobal(Offset.zero, ancestor: anchor) + scroll;
      final previous = _position;
      _position = at;
      if (move &&
          previous != null &&
          previous != at &&
          !widget.exiting &&
          !widget.still &&
          marketAnimateChanges(context)) {
        _offset = previous - at + _offset * (1 - _move.value);
        _move.duration = _enterDuration(context);
        _move.forward(from: 0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.tokens.motion;
    return SizedBox(
      key: _slot,
      child: AnimatedBuilder(
        animation: Listenable.merge([_fade, _move]),
        child: Semantics(
          label: widget.pending ? marketText(context, 'instantPending') : null,
          child: IgnorePointer(
            ignoring: widget.pending || widget.exiting,
            child: widget.child,
          ),
        ),
        builder: (context, child) {
          final animate = !widget.still && marketAnimateChanges(context);
          final fade = animate
              ? (widget.exiting ? motion.exitCurve : motion.enterCurve)
                    .transform(_fade.value)
                    .clamp(0.0, 1.0)
              : 1.0;
          final displacement = animate
              ? _offset * (1 - motion.enterCurve.transform(_move.value))
              : Offset.zero;
          return Transform.translate(
            offset:
                displacement + Offset(0, widget.exiting ? 0 : -14 * (1 - fade)),
            child: Transform.scale(
              scale: widget.exiting ? .9 + .1 * fade : 1,
              child: Opacity(
                opacity: fade * (widget.pending ? .55 : 1),
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    child!,
                    if (widget.pending)
                      Positioned(
                        right: 6,
                        top: 4,
                        child: ExcludeSemantics(
                          child: Text(
                            marketText(context, 'instantPending'),
                            style: TextStyle(
                              fontSize: 10,
                              color: context.tokens.colors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _fade.dispose();
    _move.dispose();
    super.dispose();
  }
}
