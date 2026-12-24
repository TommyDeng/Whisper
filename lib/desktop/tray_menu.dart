/// Windows 上右键托盘图标弹出的菜单。
///
/// 弹菜单的线程不在前台，点别处时 Windows 就不收菜单。所以弹之前让原生层把一个
/// 看不见的小窗口设为前台。托盘插件自己的 `bringAppToFront` 不能用：它用的是主窗口，
/// 会把聊天窗口顶出来。
library;

import 'window_attention.dart' show kDesktopChannel;

class TrayMenu {
  TrayMenu({required this.popUp});

  /// 弹出菜单，收起之后才返回。
  final Future<void> Function() popUp;

  var _open = false;
  var _again = false;

  /// 在鼠标的位置弹出菜单。菜单还开着时，先收起再重新弹。
  Future<void> show() async {
    if (_open) {
      // 系统不让同时弹两个：先收起那一个，等它返回再弹
      _again = true;
      await _native('beforeTrayMenu');
      return;
    }
    _open = true;
    try {
      do {
        _again = false;
        await _native('beforeTrayMenu');
        try {
          await popUp();
        } catch (_) {}
        await _native('afterTrayMenu');
      } while (_again);
    } finally {
      _open = false;
    }
  }

  /// 原生调用失败也照样弹菜单，不能变成右键没反应。
  Future<void> _native(String method) async {
    try {
      await kDesktopChannel.invokeMethod<void>(method);
    } catch (_) {}
  }
}
