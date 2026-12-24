/// Linux 上记住主窗口的大小和是否最大化。
///
/// Windows 由原生层做（windows/runner/window_placement.cpp），那边还记位置。
/// Linux 不记位置：Wayland 不让程序知道、也不让程序指定自己在哪，交给窗口管理器。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:window_manager/window_manager.dart';

/// 主窗口最小多大。Windows 原生层恢复位置时用的是同一个数。
const kMinWindowSize = Size(480, 560);

class WindowMemory {
  WindowMemory(this._file, {this.settle = const Duration(milliseconds: 500)});

  final Future<File> Function() _file;

  /// 拖动时大小一直在变，停下来这么久才写文件。
  final Duration settle;

  /// 没最大化时的大小。
  Size? _size;
  Timer? _pending;

  /// 恢复上次的大小。要在窗口显示之前调用；没记过或内容不对时什么都不做。
  Future<void> restore() async {
    final Object? json;
    try {
      json = jsonDecode(await (await _file()).readAsString());
    } catch (_) {
      return;
    }
    if (json case {
      'width': final num width,
      'height': final num height,
      'maximized': final bool maximized,
    } when _sane(width) && _sane(height)) {
      final size = Size(
        width.toDouble().clamp(kMinWindowSize.width, double.infinity),
        height.toDouble().clamp(kMinWindowSize.height, double.infinity),
      );
      _size = size;
      await windowManager.setSize(size);
      if (maximized) await windowManager.maximize();
    }
  }

  static bool _sane(num side) => side > 0 && side < 100000;

  /// 窗口大小变了。
  void changed() {
    _pending?.cancel();
    _pending = Timer(settle, () => unawaited(_save()));
  }

  /// 退出前调用：还没写的马上写。
  Future<void> flush() async {
    if (_pending?.isActive ?? false) await _save();
  }

  Future<void> _save() async {
    _pending?.cancel();
    try {
      // 全屏看图时的大小不算
      if (await windowManager.isFullScreen()) return;
      final maximized = await windowManager.isMaximized();
      if (!maximized) _size = await windowManager.getSize();
      final size = _size;
      if (size == null) return;
      await (await _file()).writeAsString(
        jsonEncode({
          'width': size.width,
          'height': size.height,
          'maximized': maximized,
        }),
      );
    } catch (_) {
      // 记不下来就算了，下次按默认大小打开
    }
  }
}
