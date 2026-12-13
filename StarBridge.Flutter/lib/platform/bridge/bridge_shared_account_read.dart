import 'dart:async';

import 'bridge_envelope.dart';
import 'bridge_request_operation.dart';

/// One transport read with independently cancellable consumers. Never survives
/// completion, invalidation or the last consumer leaving.
final class SharedAccountRead {
  SharedAccountRead(
    this.operation,
    this.retire,
    this._displayEnabled, {
    this.requestName = 'account.getCurrent',
    this.displayCorrelationKey = 'rootCorrelationId',
  }) {
    operation.future.then(
      (value) => _settle((subscriber) => subscriber.complete(value)),
      onError: (Object error, StackTrace stack) =>
          _settle((subscriber) => subscriber.fail(error, stack)),
    );
  }
  final BridgeRequestOperation operation;
  final void Function() retire;
  final String requestName, displayCorrelationKey;
  bool settled = false;
  BridgeEnvelope? _display;
  bool _displayEnabled;
  final _subscribers = <BridgeRequestOperation, _ReadSubscriber>{};
  final _displayObservers = <_DisplayObserver>{};

  bool hasSubscriber(BridgeRequestOperation operation) =>
      _subscribers.containsKey(operation);

  void _settle(void Function(_ReadSubscriber) finish) {
    settled = true;
    retire();
    for (final subscriber in _subscribers.values) {
      finish(subscriber);
    }
    _subscribers.clear();
    clearDisplay();
  }

  Future<void> abandon(
    BridgeRequestOperation caller,
    SharedAccountRead Function(bool displayEnabled) startReplacement,
  ) {
    final leaving = _subscribers.remove(caller);
    if (leaving == null) return caller.cancel();

    settled = true;
    retire();
    final cancellation = operation.cancel();
    leaving.fail(BridgeCancelledException(requestName), StackTrace.current);
    try {
      if (_subscribers.isNotEmpty) {
        final replacement = startReplacement(_displayEnabled);
        for (final subscriber in _subscribers.values) {
          replacement._attach(subscriber);
        }
      }
    } on Object catch (error, stack) {
      for (final subscriber in _subscribers.values) {
        subscriber.fail(error, stack);
      }
    } finally {
      _subscribers.clear();
      clearDisplay();
    }
    return cancellation;
  }

  void publishDisplay(BridgeEnvelope frame) {
    if (!_displayEnabled ||
        settled ||
        frame.payload[displayCorrelationKey] != operation.correlationId) {
      return;
    }
    _display = frame;
    for (final observer in _displayObservers.toList()) {
      if (_displayEnabled && !settled && _displayObservers.contains(observer)) {
        observer.progress(frame);
      }
    }
  }

  void clearDisplay() {
    _displayEnabled = false;
    _display = null;
    final observers = _displayObservers.toList();
    _displayObservers.clear();
    for (final observer in observers) {
      observer.progress(null);
    }
  }

  /// Delivered synchronously while handling the response, before the queued
  /// generation event. Never stored as a completed root result.
  void completeDisplay(BridgeEnvelope response) {
    if (!_displayEnabled ||
        settled ||
        response.correlationId != operation.correlationId) {
      return;
    }
    for (final observer in _displayObservers.toList()) {
      if (_displayObservers.contains(observer)) {
        observer.response?.call(response);
      }
    }
  }

  BridgeRequestOperation subscribe(
    Duration timeout,
    void Function(BridgeEnvelope?)? observer,
    void Function(BridgeEnvelope)? responseObserver,
  ) {
    // Every subscription owns its lease, even if callers reuse one callback.
    final subscriber = _ReadSubscriber(
      this,
      timeout,
      observer == null ? null : _DisplayObserver(observer, responseObserver),
    );
    _attach(subscriber);
    return subscriber.operation;
  }

  void _attach(_ReadSubscriber subscriber) {
    subscriber.read = this;
    _subscribers[subscriber.operation] = subscriber;
    if (subscriber.display case final observer?) {
      _displayObservers.add(observer);
      if (_display != null) observer.progress(_display);
    }
  }

  Future<void> _leave(
    _ReadSubscriber subscriber,
    BridgeClientException error,
  ) async {
    if (_subscribers.remove(subscriber.operation) == null) return;
    subscriber.fail(error, StackTrace.current);
    final empty = !settled && _subscribers.isEmpty;
    if (empty) {
      settled = true;
      retire();
    }
    final observer = subscriber.display;
    if (observer != null && _displayObservers.remove(observer)) {
      observer.progress(null);
    }
    if (empty) await operation.cancel();
  }
}

final class _ReadSubscriber {
  _ReadSubscriber(this.read, Duration timeout, this.display) {
    operation = BridgeRequestOperation(
      _completion.future,
      _cancel,
      correlationId: read.operation.correlationId,
    );
    _timer = Timer(timeout, _timeOut);
  }

  SharedAccountRead read;
  final _DisplayObserver? display;
  final _completion = Completer<BridgeEnvelope>();
  late final BridgeRequestOperation operation;
  late final Timer _timer;

  // The delegate follows the transport; the future and timer stay with the caller.
  Future<void> _cancel() =>
      read._leave(this, BridgeCancelledException(read.requestName));

  void _timeOut() {
    unawaited(read._leave(this, BridgeTimeoutException(read.requestName)));
  }

  void complete(BridgeEnvelope value) {
    _timer.cancel();
    _completion.complete(value);
  }

  void fail(Object error, StackTrace stack) {
    _timer.cancel();
    _completion.completeError(error, stack);
  }
}

final class _DisplayObserver {
  _DisplayObserver(this.progress, this.response);
  final void Function(BridgeEnvelope?) progress;
  final void Function(BridgeEnvelope)? response;
}
