import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../design_system/appearance/user_background.dart';
import '../../platform/storage/starbridge_data_root.dart';

/// 选图的结果。取消也算 [ok]（什么都不变）。
enum UserBackgroundChoice { ok, pickerFailed, unreadable, tooLarge }

/// 超过这两个数的图不用：解码时会占掉几百 MB 内存。
const userBackgroundMaxBytes = 40 * 1024 * 1024;
const userBackgroundMaxPixels = 64 * 1000 * 1000;

/// 只读文件头判断能不能用，不解码整张图。
Future<UserBackgroundChoice> checkUserBackgroundFile(String path) async {
  try {
    final file = File(path);
    if (await file.length() > userBackgroundMaxBytes) {
      return UserBackgroundChoice.tooLarge;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await file.readAsBytes(),
    );
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final pixels = descriptor.width * descriptor.height;
      descriptor.dispose();
      return pixels > userBackgroundMaxPixels
          ? UserBackgroundChoice.tooLarge
          : UserBackgroundChoice.ok;
    } finally {
      buffer.dispose();
    }
  } on Exception {
    // 读不到，或不是图片。
    return UserBackgroundChoice.unreadable;
  }
}

/// 用户选的背景图。只存在这台电脑上，和 Host 的设置版本无关
/// （和来私信闪烁、侧栏收起是同一类文件）。只记图片路径和三个数值，不复制图片。
final class UserBackgroundPreference
    extends ValueNotifier<UserBackgroundImage?> {
  UserBackgroundPreference(
    File? file, {
    StarBridgeDataRoot? dataRoot,
    Future<String?> Function(String title)? pickImage,
    Future<UserBackgroundChoice> Function(String path)? checkImage,
  }) : _source = file,
       _checkImage = checkImage ?? checkUserBackgroundFile,
       _dataRoot = dataRoot ?? StarBridgeDataRoot.device,
       _pickImage = pickImage ?? _nativePick,
       super(null) {
    _read = _load();
  }

  static const _maxBytes = 8192;

  final File? _source;
  final StarBridgeDataRoot _dataRoot;
  final Future<String?> Function(String title) _pickImage;
  final Future<UserBackgroundChoice> Function(String path) _checkImage;
  File? get file => _source == null ? null : _dataRoot.resolveFile(_source);
  late final Future<void> _read;
  Future<void> _writing = Future.value();
  bool _changed = false;
  bool _disposed = false;

  /// This device's file; null off Windows and in tests (kept in memory).
  static File? deviceFile() {
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        root.isEmpty ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return File('$root/ui-background.json');
  }

  static Future<String?> _nativePick(String title) =>
      const MethodChannel('starbridge/gameplay_files')
          .invokeMethod<String>('pickAppBackground', title);

  /// Completes once the saved choice (if any) has been read.
  Future<void> get ready => _read;

  /// 打开选图对话框；选了能用的图就用上，用不了时保持原来的。
  Future<UserBackgroundChoice> choose(String dialogTitle) async {
    final String? path;
    try {
      path = await _pickImage(dialogTitle);
    } on PlatformException {
      return UserBackgroundChoice.pickerFailed;
    } on MissingPluginException {
      return UserBackgroundChoice.pickerFailed;
    }
    if (path == null || path.isEmpty || _disposed) {
      return UserBackgroundChoice.ok;
    }
    final checked = await _checkImage(path);
    if (checked != UserBackgroundChoice.ok || _disposed) return checked;
    final current = value;
    await save(
      current == null
          ? UserBackgroundImage(path: path)
          : current.copyWith(path: path),
    );
    return UserBackgroundChoice.ok;
  }

  /// 拖动滑块时只更新画面，松手时再 [save]。
  void preview(UserBackgroundImage image) {
    _changed = true;
    value = image;
  }

  Future<void> save(UserBackgroundImage? image) {
    _changed = true;
    value = image;
    return _writing = _writing.then((_) => _write(image));
  }

  Future<void> _write(UserBackgroundImage? image) async {
    final target = file;
    if (target == null) return;
    try {
      if (image == null) {
        if (await target.exists()) await target.delete();
        return;
      }
      await target.parent.create(recursive: true);
      await target.writeAsString(
        jsonEncode({
          'path': image.path,
          'frameBlur': image.frameBlur,
          'coreBlur': image.coreBlur,
          'extraDim': image.extraDim,
        }),
        flush: true,
      );
    } on FileSystemException {
      // 写不进去：本次运行照常生效，下次启动回到上次保存的。
    }
  }

  Future<void> _load() async {
    final source = file;
    if (source == null) return;
    try {
      if (!await source.exists() || await source.length() > _maxBytes) return;
      final saved = decode(await source.readAsString());
      // 读文件期间用户已经改过，以用户的为准。
      if (!_changed && !_disposed) value = saved;
    } on FileSystemException {
      return;
    }
  }

  static UserBackgroundImage? decode(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      final path = json['path'];
      if (path is! String || path.isEmpty) return null;
      double read(String key, double fallback, double max) {
        final v = json[key];
        return v is num && v.isFinite
            ? v.toDouble().clamp(0, max).toDouble()
            : fallback;
      }

      return UserBackgroundImage(
        path: path,
        frameBlur: read(
          'frameBlur',
          UserBackgroundImage.defaultFrameBlur,
          UserBackgroundImage.maxFrameBlur,
        ),
        coreBlur: read(
          'coreBlur',
          UserBackgroundImage.defaultCoreBlur,
          UserBackgroundImage.maxCoreBlur,
        ),
        extraDim: read('extraDim', 0, UserBackgroundImage.maxExtraDim),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class UserBackgroundScope extends InheritedWidget {
  const UserBackgroundScope({
    required this.preference,
    required super.child,
    super.key,
  });

  final UserBackgroundPreference preference;

  static UserBackgroundPreference? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UserBackgroundScope>()
      ?.preference;

  @override
  bool updateShouldNotify(UserBackgroundScope oldWidget) =>
      !identical(preference, oldWidget.preference);
}
