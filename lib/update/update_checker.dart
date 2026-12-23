/// 定期检查有没有新版本，供联系人页提示。只查版本号，不下载也不安装。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_update.dart';

class UpdateChecker extends ChangeNotifier {
  UpdateChecker({
    required this.latestVersion,
    required this.currentVersion,
    this.firstDelay = const Duration(seconds: 30),
    this.interval = const Duration(hours: 24),
    this.retryDelay = const Duration(hours: 1),
  });

  /// 最新正式版的版本号；查不到返回 null。
  final Future<String?> Function() latestVersion;
  final Future<String> Function() currentVersion;

  /// 启动后先等一会儿：开机自启时网络往往还没好。
  final Duration firstDelay;
  final Duration interval;

  /// 没查到时隔多久再试。
  final Duration retryDelay;

  Timer? _timer;

  /// 比当前更新的版本；没有或还没查到时为 null。
  String? get available => _available;
  String? _available;

  /// 开始定期检查。重复调用无效果。
  void start() => _timer ??= Timer(firstDelay, _run);

  Future<void> _run() async {
    var checked = false;
    try {
      checked = await _check();
    } catch (_) {
      // 查不到就等下次
    }
    // 期间被 dispose 了就不再排下一次
    if (_timer != null) _timer = Timer(checked ? interval : retryDelay, _run);
  }

  Future<bool> _check() async {
    final latest = await latestVersion();
    if (latest == null) return false;
    final newer = compareVersions(latest, await currentVersion()) > 0;
    final available = newer ? latest : null;
    if (_timer != null && available != _available) {
      _available = available;
      notifyListeners();
    }
    return true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
