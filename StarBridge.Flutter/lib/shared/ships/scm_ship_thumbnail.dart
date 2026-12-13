import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../remote_image.dart';
import '../remote_image_loader.dart';

typedef ShipThumbnailReader = Future<String?> Function(String model);

class ShipThumbnailScope extends InheritedNotifier<ChangeNotifier> {
  const ShipThumbnailScope({
    required this.read,
    required super.child,
    this.specifications,
    super.notifier,
    this.revision = 0,
    super.key,
  });
  final ShipThumbnailReader? read;
  final Map<String, Object?>? Function(String model)? specifications;
  final int revision;
  /// The cached specifications, or null while the one shared read is started:
  /// the same cached request a thumbnail uses, so a model is read once whether
  /// the card or the thumbnail asks first. The scope notifies when it lands.
  Map<String, Object?>? specificationsFor(String model) {
    final cached = specifications?.call(model);
    if (cached == null) unawaited(read?.call(model));
    return cached;
  }

  static ShipThumbnailScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShipThumbnailScope>();
  @override
  bool updateShouldNotify(ShipThumbnailScope oldWidget) =>
      super.updateShouldNotify(oldWidget) ||
      read != oldWidget.read ||
      specifications != oldWidget.specifications ||
      revision != oldWidget.revision;
}

/// Model lookup uses the existing Host exact-identity catalogue command. Image
/// bytes still belong to RemoteImageScope and its transport/cache policy.
class BridgeShipThumbnailScope extends StatefulWidget {
  const BridgeShipThumbnailScope({
    required this.session,
    required this.child,
    super.key,
  });
  final BridgeClientSession? session;
  final Widget child;
  @override
  State<BridgeShipThumbnailScope> createState() => _BridgeShipThumbnailState();
}

class _BridgeShipThumbnailState extends State<BridgeShipThumbnailScope> {
  final _reads = <String, _ShipThumbnailLookup>{};
  final _specificationsChanged = ValueNotifier(0);
  void Function()? _unobserve;
  RemoteImageLoader? _images;
  bool _online = false;
  int _epoch = 0;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final images = RemoteImageScope.of(context);
    if (identical(images, _images)) return;
    _images?.removeListener(_modeChanged);
    _images = images;
    _online = images?.online == true;
    images?.addListener(_modeChanged);
    _epoch++;
    _reads.clear();
  }

  void _modeChanged() {
    final online = _images?.online == true;
    if (!mounted || online == _online) return;
    setState(() {
      _online = online;
      _epoch++;
      _reads.clear();
    });
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    final session = widget.session;
    if (session == null || session.isClosed) return;
    _unobserve = session.observeGenerationChanges((_, _) {
      if (!mounted) return;
      setState(() {
        _epoch++;
        _reads.clear();
      });
    });
  }

  @override
  void didUpdateWidget(BridgeShipThumbnailScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    _unobserve?.call();
    _epoch++;
    _reads.clear();
    _bind();
  }

  BridgeClientSession? get _readableSession {
    final session = widget.session;
    if (session == null ||
        session.isClosed ||
        session.connectionModeChanging ||
        !session.hostCapabilities.contains('ships.specifications') ||
        _images?.online != true) {
      return null;
    }
    return session;
  }

  _ShipThumbnailLookup? _cached(String model, DateTime now) {
    final entry = _reads[model];
    return entry != null && now.isBefore(entry.expires) ? entry : null;
  }

  Map<String, Object?>? _specificationsFor(String model) =>
      _readableSession == null ? null : _cached(model, DateTime.now())?.facts;

  Future<String?> _read(String model) async {
    final session = _readableSession;
    if (session == null) return null;
    final now = DateTime.now();
    final cached = _cached(model, now);
    if (cached != null) return cached.thumbnail;
    // Only expired lookups are dropped: a live one (in flight, failed or not
    // found) still answers its model, so the card and the thumbnail never read
    // the same model twice within its minute. Live entries are requests made in
    // the last minute, so the map stays bounded by the request rate.
    if (_reads.length >= 128) {
      _reads.removeWhere((_, entry) => !now.isBefore(entry.expires));
    }
    final entry = _ShipThumbnailLookup(now.add(const Duration(minutes: 1)));
    _reads[model] = entry;
    entry.thumbnail = _fetch(session, model, _epoch).then((facts) {
      if (facts == null) return null;
      if (identical(_reads[model], entry)) {
        entry.facts = facts;
        _specificationsChanged.value++;
      }
      if (facts['state'] != 'ready') return null;
      final url = facts['thumbnailUrl'];
      return url is String && remoteImageUri(url) != null ? url : null;
    });
    return entry.thumbnail;
  }

  Future<Map<String, Object?>?> _fetch(
    BridgeClientSession session,
    String model,
    int epoch,
  ) async {
    final generation = session.activeGeneration;
    bool current() =>
        mounted &&
        epoch == _epoch &&
        session == _readableSession &&
        generation == session.activeGeneration;
    try {
      final account = await session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
      if (!current() ||
          !hasRelayAccount(account) ||
          account.sessionGeneration != generation) {
        return null;
      }
      final response = await session.request(
        'ships.specifications',
        accountContext: account.accountContext,
        payload: {'schemaVersion': 1, 'model': model},
        timeout: const Duration(seconds: 25),
      );
      if (!current() ||
          response.sessionGeneration != generation ||
          response.accountContext?.environment !=
              account.accountContext?.environment ||
          response.accountContext?.authority !=
              account.accountContext?.authority ||
          response.accountContext?.subject != account.accountContext?.subject ||
          response.payload['schemaVersion'] != 1) {
        return null;
      }
      final facts = response.payload['specifications'];
      return facts is Map ? Map<String, Object?>.unmodifiable(facts) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) =>
      ShipThumbnailScope(
        read: _read,
        specifications: _specificationsFor,
        notifier: _specificationsChanged,
        revision: _epoch,
        child: widget.child,
      );

  @override
  void dispose() {
    _epoch++;
    _unobserve?.call();
    _images?.removeListener(_modeChanged);
    _reads.clear();
    _specificationsChanged.dispose();
    super.dispose();
  }
}

class _ShipThumbnailLookup {
  _ShipThumbnailLookup(this.expires);

  final DateTime expires;
  late final Future<String?> thumbnail;
  Map<String, Object?>? facts;
}

/// Mount only after the bundled catalogue image is absent or failed. Private
/// custom-image widgets never use this fallback.
class ScmShipThumbnail extends StatefulWidget {
  const ScmShipThumbnail({
    required this.model,
    required this.placeholder,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.compact = false,
    super.key,
  });
  final String model;
  final Widget placeholder;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final bool compact;
  @override
  State<ScmShipThumbnail> createState() => _ScmShipThumbnailState();
}

class _ScmShipThumbnailState extends State<ScmShipThumbnail> {
  ShipThumbnailReader? _reader;
  String? _url;
  int _epoch = 0, _revision = -1;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = ShipThumbnailScope.of(context);
    if (_reader == scope?.read && _revision == scope?.revision) return;
    _reader = scope?.read;
    _revision = scope?.revision ?? -1;
    _load();
  }

  @override
  void didUpdateWidget(ScmShipThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) _load();
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    _url = null;
    final read = _reader;
    if (read == null || widget.model.trim().isEmpty) return;
    String? url;
    try {
      url = await read(widget.model);
    } catch (_) {
      /* Keep placeholder. */
    }
    if (mounted && epoch == _epoch) setState(() => _url = url);
  }

  @override
  Widget build(BuildContext context) => _url == null
      ? widget.placeholder
      : RemoteImage(
          _url!,
          kind: RemoteImageResourceKind.ship,
          followRedirects: false,
          fit: widget.fit,
          alignment: widget.alignment,
          excludeFromSemantics: widget.compact,
          errorBuilder: (_, _, _) => widget.placeholder,
        );
}
