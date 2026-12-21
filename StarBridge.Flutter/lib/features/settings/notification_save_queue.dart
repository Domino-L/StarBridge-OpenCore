import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'notification_editor_frame.dart';
import 'notification_settings_models.dart';
import 'notification_settings_module.dart';

typedef NotificationEdit = NotificationSettingsValue Function(
  NotificationSettingsValue,
);

Future<bool> saveNotificationField(
  BuildContext context,
  String field,
  NotificationSettingsValue displayed,
  Future<bool> Function(NotificationSettingsValue) save,
  NotificationEdit change,
) {
  if (!context.mounted) return Future.value(false);
  final queue = NotificationSaveScope.of(context);
  if (queue == null) return save(change(displayed));
  final module = queue.module;
  return queue.submit(field, change, () async {
    final current = module?.projection.value;
    if (current != null && !current.canEdit) return false;
    final ok = await save(change(current?.settings ?? displayed));
    if (!ok && queue._jobs.isNotEmpty) {
      queue._failure =
          module?.projection.value.failure ??
          NotificationSettingsFailure.writeFailed;
    }
    return ok;
  });
}

/// Only pending operations are kept here. Each write reads its own owner's
/// latest receipt, so failed changes cannot leak into later submissions.
class NotificationSaveQueue extends ChangeNotifier {
  NotificationSaveQueue([this.module]);
  final NotificationSettingsModule? module;
  final _pending = <Object, Object>{};
  final _jobs = <Future<void> Function()>[];
  Completer<void>? _idle;
  bool _retired = false;
  // A later receipt in the same burst must not hide an earlier failure.
  NotificationSettingsFailure? _failure;
  NotificationSettingsFailure? get failure => _failure;
  void clearFailure() => _failure = null;
  final _reverts = <Object, int>{};
  int reverts(Object field) => _reverts[field] ?? 0;

  bool get busy => _idle != null;
  bool pending(Object field) => _pending.containsKey(field);
  T? intent<T>(Object field) => _pending[field] as T?;
  Future<void> get settled => _idle?.future ?? Future.value();

  NotificationSettingsValue project(NotificationSettingsValue saved) {
    for (final edit in _pending.values.whereType<NotificationEdit>()) {
      saved = edit(saved);
    }
    return saved;
  }

  Future<bool> submit(
    Object field,
    Object intent,
    Future<bool> Function() save,
  ) {
    if (_retired || pending(field)) return Future.value(false);
    if (!busy) clearFailure();
    final result = Completer<bool>();
    final source = currentStarBridgeActivationSource;
    _pending[field] = intent;
    _jobs.add(() async {
      var ok = false;
      try {
        if (!_retired) ok = await runStarBridgeActivation<bool>(source, save);
      } catch (_) {
        // Domain owners display their own failure feedback.
        ok = false;
      } finally {
        // FormFieldState may have changed even when a failed write
        // completed before the first pending frame was painted.
        if (!ok) _reverts[field] = reverts(field) + 1;
        _pending.remove(field);
        result.complete(ok && !_retired);
        if (!_retired) notifyListeners();
      }
    });
    if (!busy) {
      _idle = Completer<void>();
      unawaited(_drain());
    }
    notifyListeners();
    return result.future;
  }

  Future<void> _drain() async {
    while (_jobs.isNotEmpty) {
      await _jobs.removeAt(0)();
    }
    final idle = _idle!;
    _idle = null;
    idle.complete();
    if (!_retired) notifyListeners();
  }

  @override
  void dispose() {
    _retired = true;
    _pending.clear();
    super.dispose();
  }
}

class NotificationSaveScope extends InheritedNotifier<NotificationSaveQueue> {
  const NotificationSaveScope({
    required super.notifier,
    required super.child,
    super.key,
  });
  static NotificationSaveQueue? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NotificationSaveScope>()
      ?.notifier;
}

class NotificationSaveFrame extends StatefulWidget {
  const NotificationSaveFrame({
    required this.owner,
    required this.child,
    this.session,
    super.key,
  });
  final Object owner;
  final BridgeClientSession? session;
  final Widget child;
  @override
  State<NotificationSaveFrame> createState() => _SaveFrameState();
}

class _SaveFrameState extends State<NotificationSaveFrame> {
  late NotificationSaveQueue queue;
  late Future<bool> Function() guard;
  StreamSubscription? events;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    final owner = widget.owner;
    final current = queue = NotificationSaveQueue(
      owner is NotificationSettingsModule ? owner : null,
    );
    bool active() =>
        mounted &&
        identical(queue, current) &&
        identical(notificationLeaveGuards[owner], guard);
    guard = () async {
      while (active() && current.busy) {
        await current.settled;
      }
      return active();
    };
    notificationLeaveGuards[owner] = guard;
    events = widget.session?.events.listen((event) {
      if (active() &&
          (event.name == 'account.changed' ||
              event.name == 'bootstrap.invalidated')) {
        _detach(owner);
        setState(_attach);
      }
    });
  }

  void _detach(Object owner) {
    if (identical(notificationLeaveGuards[owner], guard)) {
      notificationLeaveGuards[owner] = null;
    }
    unawaited(events?.cancel());
    queue.dispose();
  }

  @override
  void didUpdateWidget(NotificationSaveFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.owner, widget.owner) ||
        !identical(oldWidget.session, widget.session)) {
      _detach(oldWidget.owner);
      _attach();
    }
  }

  @override
  void dispose() {
    _detach(widget.owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationSaveScope(
    key: ObjectKey(queue),
    notifier: queue,
    child: widget.child,
  );
}
