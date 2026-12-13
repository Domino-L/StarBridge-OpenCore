import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

class HomeShelfCarousel extends StatefulWidget {
  const HomeShelfCarousel({
    super.key,
    required this.height,
    required this.gap,
    required this.entries,
    required this.reduceMotion,
  });

  final double height, gap;
  final List<({String id, double width, bool important, Widget child})> entries;
  final bool reduceMotion;

  @override
  State<HomeShelfCarousel> createState() => _HomeShelfCarouselState();
}

class _HomeShelfCarouselState extends State<HomeShelfCarousel> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _position = ValueNotifier(0.0);
  Timer? _wheelEnd;
  Duration? _lastWheel;
  double _wheelSpeed = 0;
  double? _destination;
  String? _newCard;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_positionChanged);
  }

  void _positionChanged() => _position.value = _scroll.offset;

  @override
  void didUpdateWidget(HomeShelfCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion && !oldWidget.reduceMotion) {
      _newCard = null;
      final destination = _destination;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _stop();
        if (destination != null) _jump(destination);
      });
    }
    final entries = widget.entries;
    if (entries.isEmpty || !_scroll.hasClients) return;
    final offset = _scroll.offset;
    final old = oldWidget.entries;
    if (offset <= .5) {
      if (!widget.reduceMotion &&
          entries.first.important &&
          !old.any(
            (entry) => entry.id == entries.first.id && entry.important,
          )) {
        _newCard = entries.first.id;
      }
      return;
    }
    // Keep the same card under the viewport edge if priority order changes.
    var oldStart = 0.0;
    for (final entry in old) {
      final next = oldStart + entry.width + oldWidget.gap;
      if (next > offset) {
        var newStart = 0.0;
        for (final candidate in entries) {
          if (candidate.id == entry.id) {
            final delta = newStart - oldStart;
            if (delta.abs() > .5) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _scroll.hasClients) {
                  _jump(_scroll.offset + delta);
                }
              });
            }
            break;
          }
          newStart += candidate.width + widget.gap;
        }
        break;
      }
      oldStart = next;
    }
  }

  @override
  void dispose() {
    _wheelEnd?.cancel();
    _scroll.dispose();
    _position.dispose();
    super.dispose();
  }

  double _clamp(double offset) =>
      offset.clamp(0.0, _scroll.position.maxScrollExtent);

  void _jump(double offset) => _scroll.jumpTo(_clamp(offset));

  void _stop() {
    _wheelEnd?.cancel();
    _lastWheel = null;
    _wheelSpeed = 0;
    _destination = null;
    if (_scroll.hasClients) _jump(_scroll.offset);
  }

  void _animate(double offset, {required bool arrow}) {
    final target = _clamp(offset);
    if (widget.reduceMotion) {
      _jump(target);
    } else if ((target - _scroll.offset).abs() > .5) {
      _destination = arrow ? target : null;
      unawaited(
        _scroll
            .animateTo(
              target,
              duration: Duration(milliseconds: arrow ? 320 : 400),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (_destination == target) _destination = null;
            }),
      );
    }
  }

  void _coast(double speed) {
    if (!widget.reduceMotion && speed.abs() > 50) {
      final distance = (speed * .14).clamp(-360.0, 360.0);
      _animate(_scroll.offset + distance, arrow: false);
    }
  }

  void _step(bool forward) {
    final mark = _destination ?? _scroll.offset;
    final entries = widget.entries;
    var index = 0;
    var start = 0.0;
    for (; index < entries.length - 1; index++) {
      final width = entries[index].width + widget.gap;
      if (start + width > mark + .5) break;
      start += width;
    }
    final targetIndex = (index + (forward ? 2 : -2)).clamp(0, entries.length);
    var target = mark;
    if (forward) {
      for (var i = index; i < targetIndex; i++) {
        target += entries[i].width + widget.gap;
      }
    } else {
      for (var i = targetIndex; i < index; i++) {
        target -= entries[i].width + widget.gap;
      }
      if (targetIndex == 0) target = 0;
    }
    _stop();
    _animate(target, arrow: true);
  }

  void _signal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    final delta = event.scrollDelta;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final double horizontal;
    if (delta.dx.abs() > delta.dy.abs()) {
      horizontal = delta.dx;
    } else if (shift) {
      horizontal = delta.dy;
    } else {
      return;
    }
    if (horizontal == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_scroll.hasClients) return;
      _destination = null;
      _jump(_scroll.offset + horizontal);
      if (widget.reduceMotion) return;
      final elapsed = event.timeStamp - (_lastWheel ?? event.timeStamp);
      final ms = elapsed.inMilliseconds.clamp(12, 100);
      _wheelSpeed = horizontal * 1000 / ms;
      _lastWheel = event.timeStamp;
      _wheelEnd?.cancel();
      _wheelEnd = Timer(const Duration(milliseconds: 85), () {
        _lastWheel = null;
        _coast(_wheelSpeed);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final inserted = _newCard;
    final contentWidth = entries.fold<double>(
      -widget.gap,
      (width, item) => width + item.width + widget.gap,
    );
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final end = math.max(0.0, contentWidth - constraints.maxWidth);
          return Listener(
            onPointerSignal: _signal,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  onPointerDown: (_) => _stop(),
                  onPointerPanZoomStart: (_) => _stop(),
                  child: RawGestureDetector(
                    gestures: {
                      _ShelfDrag:
                          GestureRecognizerFactoryWithHandlers<_ShelfDrag>(
                            _ShelfDrag.new,
                            (drag) => drag
                              ..dragStartBehavior = DragStartBehavior.down
                              ..onlyAcceptDragOnThreshold = true
                              ..minFlingDistance = 6
                              ..onStart = (_) {
                                _stop();
                              }
                              ..onUpdate = (event) {
                                _jump(_scroll.offset - event.primaryDelta!);
                              }
                              ..onEnd = (event) {
                                _coast(-event.primaryVelocity!);
                              },
                          ),
                    },
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      controller: _scroll,
                      physics: const NeverScrollableScrollPhysics(),
                      child: Row(
                        children: [
                          for (var i = 0; i < entries.length; i++)
                            Padding(
                              key: ValueKey(entries[i].id),
                              padding: EdgeInsets.only(
                                right: i == entries.length - 1 ? 0 : widget.gap,
                              ),
                              child: SizedBox(
                                width: entries[i].width,
                                height: widget.height,
                                child:
                                    entries[i].id == inserted &&
                                        !widget.reduceMotion
                                    ? TweenAnimationBuilder<double>(
                                        tween: Tween(begin: 0, end: 1),
                                        duration: const Duration(
                                          milliseconds: 240,
                                        ),
                                        child: entries[i].child,
                                        builder: (_, opacity, child) => Opacity(
                                          opacity: opacity,
                                          child: child,
                                        ),
                                      )
                                    : entries[i].child,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                ValueListenableBuilder<double>(
                  valueListenable: _position,
                  builder: (context, offset, _) => Stack(
                    fit: StackFit.expand,
                    children: [
                      if (offset > .5)
                        _ShelfArrow(forward: false, onTap: () => _step(false)),
                      if (end - offset > .5)
                        _ShelfArrow(forward: true, onTap: () => _step(true)),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ShelfDrag extends HorizontalDragGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => globalDistanceMoved.abs() > 6;
}

class _ShelfArrow extends StatelessWidget {
  const _ShelfArrow({required this.forward, required this.onTap});

  final bool forward;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final ground = tokens.surfaces.ground.fill;
    return Positioned(
      left: forward ? null : 0,
      right: forward ? 0 : null,
      top: 0,
      bottom: 0,
      width: 82,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: forward ? Alignment.centerLeft : Alignment.centerRight,
                  end: forward ? Alignment.centerRight : Alignment.centerLeft,
                  colors: [ground.withValues(alpha: 0), ground],
                ),
              ),
            ),
          ),
          Align(
            alignment: forward ? Alignment.centerRight : Alignment.centerLeft,
            child: Material(
              color: ground,
              shape: CircleBorder(
                side: BorderSide(color: tokens.surfaces.panel.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key(forward ? 'home-shelf-next' : 'home-shelf-previous'),
                onTap: onTap,
                child: Tooltip(
                  message: AppStrings.of(
                    context,
                  ).text(forward ? 'home.shelf.next' : 'home.shelf.previous'),
                  child: SizedBox.square(
                    dimension: 38,
                    child: Center(child: Text(forward ? '›' : '‹')),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
