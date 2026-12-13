import 'package:flutter/widgets.dart';

/// Display state only, held by the native window owner between engines.
/// Text stays in its original composer: any unsent input blocks reclamation.
final class AuxiliaryWindowMemory {
  final values = <String, Object?>{};
  final readers = <Object, VoidCallback>{};
  final blockers = <Object, bool Function()>{};

  /// Live proof that a mounted composer participates in capture + durable flush.
  /// These callbacks are never included in retained display state.
  final draftCaptures = <Object, String? Function()>{};
  bool capturesDraft(String key) =>
      draftCaptures.values.any((read) => read() == key);

  Map<String, Object?> capture() {
    for (final read in readers.values) {
      read();
    }
    return {
      'canReclaim': !blockers.values.any((blocked) => blocked()),
      'state': Map<String, Object?>.of(values),
    };
  }

  void remove(Object owner) {
    readers.remove(owner);
    blockers.remove(owner);
    draftCaptures.remove(owner);
  }

  void restore(Object? state) {
    values.clear();
    if (state is Map) values.addAll(Map<String, Object?>.from(state));
  }
}

class AuxiliaryWindowScope extends InheritedWidget {
  const AuxiliaryWindowScope({
    required this.memory,
    required super.child,
    super.key,
  });
  final AuxiliaryWindowMemory memory;
  static AuxiliaryWindowMemory? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AuxiliaryWindowScope>()
      ?.memory;
  @override
  bool updateShouldNotify(AuxiliaryWindowScope oldWidget) =>
      memory != oldWidget.memory;
}
