import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// One dialog-local draft. Keep excess saved values visible until explicitly
/// removed, even if the module's capacity has since decreased.
class ProfilePickerSlots extends ChangeNotifier {
  ProfilePickerSlots({
    required this.prefix,
    required this.capacity,
    required List<String> initial,
    int? initialSlot,
  }) : _values = [
         ...initial,
         for (var i = initial.length; i < capacity; i++) null,
       ] {
    if (initialSlot != null &&
        initialSlot >= 0 &&
        initialSlot < length &&
        _values[initialSlot] == null) {
      _initial = initialSlot;
    }
  }

  final String prefix;
  final int capacity;
  final List<String?> _values;
  int get length => _values.length;
  List<String> get result => List.unmodifiable(_values.whereType<String>());
  int get count => _values.whereType<String>().length;
  // Trailing empty slots don't change the saved order.
  bool get hasGaps => _values.take(count).contains(null);
  bool get full => count >= capacity;
  String? operator [](int index) => _values[index];
  int indexOf(String id) => _values.indexOf(id);

  final panel = GlobalKey();
  late final _anchors = List.generate(length, (_) => GlobalKey());
  late final _focus = List.generate(length, (_) => FocusNode());
  int? _initial, _target;
  bool outside = false;
  bool dragging = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    for (final node in _focus) {
      node.dispose();
    }
    super.dispose();
  }

  void add(String id) {
    if (full || indexOf(id) >= 0) return;
    _values[_initial ?? _values.indexOf(null)] = id;
    _changed();
  }

  void remove(int index) {
    _values[index] = null;
    _changed();
  }

  void _changed() {
    _initial = null;
    notifyListeners();
  }

  void _move(int from, int to, {bool keyboard = false}) {
    final id = this[from];
    if (id == null || from == to) return;
    _values[from] = this[to];
    _values[to] = id;
    _changed();
    if (keyboard) _focus[to].requestFocus();
  }

  // Use the pointer in each box's local coordinates, including scaled
  // achievement panels. Whitespace *inside* the panel never removes an item.
  bool _contains(GlobalKey key, Offset global) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    return box != null &&
        box.attached &&
        box.hasSize &&
        box.size.contains(box.globalToLocal(global));
  }

  int? _hit(Offset point) {
    for (var i = 0; i < length; i++) {
      if (_contains(_anchors[i], point)) return i;
    }
    return null;
  }

  void _track(Offset point, int? from) {
    if (_disposed) return;
    final next = _hit(point);
    final out = from != null && !_contains(panel, point);
    if (next == _target && out == outside) return;
    _target = next;
    outside = out;
    notifyListeners();
  }

  void _finish(Offset? point, String id, int? from) {
    if (_disposed || !dragging) return;
    dragging = outside = false;
    _target = null;
    notifyListeners();
    if (point == null || panel.currentContext == null) return;
    final hit = _hit(point);
    if (from != null) {
      if (from >= length || this[from] != id) return;
      if (hit != null) {
        _move(from, hit);
      } else if (!_contains(panel, point)) {
        remove(from);
      }
    } else if (hit != null && indexOf(id) < 0 && (!full || this[hit] != null)) {
      _values[hit] = id;
      _changed();
    }
  }

  Widget source({
    required String id,
    required Widget child,
    required Widget art,
    int? from,
  }) {
    return Listener(
      onPointerCancel: (_) => _finish(null, id, from),
      child: Draggable<String>(
        data: id,
        maxSimultaneousDrags: 1,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        ignoringFeedbackPointer: false,
        onDragStarted: () {
          dragging = true;
          notifyListeners();
        },
        onDragUpdate: (event) => _track(event.globalPosition, from),
        onDragEnd: (event) => _finish(event.offset, id, from),
        feedback: FractionalTranslation(
          translation: const Offset(-.5, -.5),
          child: MouseRegion(
            cursor: SystemMouseCursors.grabbing,
            child: Opacity(
              opacity: .76,
              child: Material(
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.circular(8),
                child: SizedBox.square(
                  dimension: 76,
                  child: IgnorePointer(child: art),
                ),
              ),
            ),
          ),
        ),
        child: child,
      ),
    );
  }
}

class ProfilePickerSlot extends StatefulWidget {
  const ProfilePickerSlot({
    required this.slots,
    required this.index,
    required this.child,
    this.art,
    this.label,
    super.key,
  });
  final ProfilePickerSlots slots;
  final int index;
  final Widget child;
  final Widget? art;
  final String? label;
  @override
  State<ProfilePickerSlot> createState() => _SlotState();
}

class _SlotState extends State<ProfilePickerSlot> {
  bool _hover = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    final slots = widget.slots;
    final i = widget.index;
    final id = slots[i];
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final highlighted = (slots.dragging ? slots._target : slots._initial) == i;
    final remove = strings.text('profile.picker.remove');
    final focus = slots._focus[i];
    void takeOut() => slots.remove(i);
    void move(int delta) => slots._move(i, i + delta, keyboard: true);
    final cursor = slots.dragging
        ? SystemMouseCursors.grabbing
        : SystemMouseCursors.grab;
    final target = Stack(
      key: slots._anchors[i],
      fit: StackFit.expand,
      children: [
        if (id == null)
          widget.child
        else
          Semantics(
            label: widget.label,
            customSemanticsActions: {
              if (i > 0)
                CustomSemanticsAction(
                  label: strings.text('profile.picker.left'),
                ): () =>
                    move(-1),
              if (i + 1 < slots.length)
                CustomSemanticsAction(
                  label: strings.text('profile.picker.right'),
                ): () =>
                    move(1),
              CustomSemanticsAction(label: remove): takeOut,
            },
            child: CallbackShortcuts(
              bindings: {
                if (i > 0)
                  const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                      move(-1),
                if (i + 1 < slots.length)
                  const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                      move(1),
                const SingleActivator(LogicalKeyboardKey.delete): takeOut,
                const SingleActivator(LogicalKeyboardKey.backspace): takeOut,
              },
              child: MouseRegion(
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    slots.source(
                      id: id,
                      from: i,
                      art: widget.art!,
                      child: InkWell(
                        focusNode: focus,
                        mouseCursor: cursor,
                        onFocusChange: (value) =>
                            setState(() => _focused = value),
                        onTap: focus.requestFocus,
                        child: widget.child,
                      ),
                    ),
                    if ((_hover || _focused) && !slots.dragging)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: StarBridgeTooltip(
                          message: remove,
                          child: Material(
                            shape: const CircleBorder(),
                            color: tokens.surfaces.raised.fill,
                            child: InkWell(
                              key: Key('${slots.prefix}-slot-remove-$i'),
                              customBorder: const CircleBorder(),
                              onTap: takeOut,
                              child: SizedBox.square(
                                dimension: 26,
                                child: Center(
                                  child: StarBridgeIcon(
                                    StarBridgeIconSemantic.windowClose,
                                    size: 14,
                                    color: tokens.colors.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (highlighted)
          IgnorePointer(
            child: DecoratedBox(
              key: Key('${slots.prefix}-target-$i'),
              decoration: BoxDecoration(
                color: tokens.colors.accent.withValues(alpha: .20),
                border: Border.all(color: tokens.colors.accent, width: 2.5),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
      ],
    );
    return SizedBox.expand(key: Key('${slots.prefix}-slot-$i'), child: target);
  }
}
