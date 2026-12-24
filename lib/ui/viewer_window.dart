/// 看大图时的窗口：切全屏，关掉之后还原成打开前的样子。
///
/// 要求见 docs/ux-round-2026-12.md 第 3 节“看图”。
library;

import 'dart:async';

import 'package:window_manager/window_manager.dart';

import '../storage/settings_store.dart';

/// 系统窗口和“上次是不是全屏”；测试时替换。
class ViewerWindow {
  const ViewerWindow();

  static const _setting = 'imageViewerFullScreen';

  /// 切换失败时返回 false。
  Future<bool> setFullScreen(bool value) async {
    try {
      await windowManager.setFullScreen(value);
    } catch (_) {
      return false;
    }
    try {
      // Linux 上窗口管理器晚一点才照办，等它真的变了再往下走，之后读到的最大化才准
      for (var i = 0; i < 20; i++) {
        if (await windowManager.isFullScreen() == value) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    } catch (_) {}
    return true;
  }

  /// 读不到时返回 null。
  Future<bool?> isMaximized() async {
    try {
      return await windowManager.isMaximized();
    } catch (_) {
      return null;
    }
  }

  Future<void> setMaximized(bool value) async {
    try {
      await (value ? windowManager.maximize() : windowManager.unmaximize());
    } catch (_) {
      // 还原不了不影响关闭
    }
  }

  Future<bool> wasFullScreen() async {
    try {
      return await SettingsStore.get(_setting) == '1';
    } catch (_) {
      return false;
    }
  }

  Future<void> remember(bool fullScreen) async {
    try {
      await SettingsStore.set(_setting, fullScreen ? '1' : '0');
    } catch (_) {
      // 记不住不影响看图
    }
  }
}

/// 看一次图期间的窗口状态。打开时创建，记下打开前是不是最大化。
///
/// 不依赖界面还在不在：切换途中界面没了，也会走完并还原。
class ViewerWindowState {
  ViewerWindowState(this._window, {required this._onFailed})
    : _maximizedBefore = _isMaximized(_window);

  final ViewerWindow _window;

  /// 没切成，[fullScreen] 退回了原来的值。
  final void Function() _onFailed;

  final Future<bool?> _maximizedBefore;
  bool _ready = false;
  bool _wanted = false;
  bool _applied = false;
  bool _touched = false;
  Future<void>? _switching;

  /// 用户要的是不是全屏；窗口可能还没切完。
  bool get fullScreen => _wanted;

  /// 正在全屏，或者正在切换。
  bool get switched => _applied || _switching != null;

  static Future<bool?> _isMaximized(ViewerWindow window) async {
    try {
      return await window.isMaximized();
    } catch (_) {
      return null;
    }
  }

  /// 底色已经不透明，聊天界面看不见了，这时才能切全屏。
  void ready() {
    _ready = true;
    unawaited(_sync());
  }

  void setFullScreen(bool value) {
    _wanted = value;
    unawaited(_sync());
  }

  /// 一次只切一个，按最后要的为准。
  Future<void> _sync() async {
    if (!_ready || (_switching == null && _wanted == _applied)) return;
    await (_switching ??= _switch());
  }

  Future<void> _switch() async {
    _touched = true;
    while (_wanted != _applied) {
      final target = _wanted;
      var ok = false;
      try {
        ok = await _window.setFullScreen(target);
      } catch (_) {}
      if (ok) {
        _applied = target;
      } else if (_wanted == target) {
        _wanted = _applied;
        _onFailed();
      }
    }
    _switching = null;
  }

  /// 还原成打开前的样子。返回窗口的大小会不会因此变回去；只是被拖动过的不会。
  Future<bool> restore() async {
    setFullScreen(false);
    await _sync();
    // 退出全屏以后再比较：全屏时的最大化状态不准
    final before = await _maximizedBefore;
    final now = before == null ? null : await _isMaximized(_window);
    if (before == null || now == null || before == now) return _touched;
    try {
      await _window.setMaximized(before);
    } catch (_) {}
    return true;
  }
}
