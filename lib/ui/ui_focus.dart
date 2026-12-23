/// 当前窗口和打开的会话，供来信提示音、闪烁提醒和“算不算读过”判断。
library;

import 'package:flutter/foundation.dart';

/// [userIsLooking] 变化时通知监听者。
class UiFocus extends ChangeNotifier {
  /// 正在看的会话；在联系人列表或不在聊天页时为 null。
  String? visibleSessionId;

  /// 应用窗口是否在前台。由 [CallHost] 根据生命周期更新。
  bool get windowFocused => _windowFocused;
  bool _windowFocused = true;
  set windowFocused(bool value) => _update(() => _windowFocused = value);

  /// 窗口被关到托盘或最小化，用户看不见主界面。
  bool get windowHidden => _windowHidden;
  bool _windowHidden = false;
  set windowHidden(bool value) => _update(() => _windowHidden = value);

  /// 用户此刻能看到主界面：窗口在前台，且没有藏到托盘或最小化。
  /// 打开着的会话只有这时收到消息才算读过。
  bool get userIsLooking => _windowFocused && !_windowHidden;

  void _update(void Function() change) {
    final before = userIsLooking;
    change();
    if (userIsLooking != before) notifyListeners();
  }

  void enterSession(String sessionId) => visibleSessionId = sessionId;

  void leaveSession(String sessionId) {
    if (visibleSessionId == sessionId) visibleSessionId = null;
  }
}
