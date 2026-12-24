/// 发现电脑刚从睡眠中醒来，让各条中继连接马上重连。
library;

import 'dart:async';

/// 每 [interval] 看一次墙上时间；两次之间隔了 [gap] 以上，说明中间睡过。
///
/// 睡眠期间定时器不走，醒来后最多 [interval] 就会触发一次。各平台都没有现成的
/// 唤醒通知可用，这样做不需要原生代码。误判（系统时间被往后拨、界面卡住十几秒）
/// 的代价只是多重连一次。
class WakeWatcher {
  WakeWatcher({
    required this.onWake,
    this.interval = const Duration(seconds: 2),
    this.gap = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final void Function() onWake;
  final Duration interval;
  final Duration gap;
  final DateTime Function() _now;

  Timer? _timer;

  /// 重复调用无效果。
  void start() {
    if (_timer != null) return;
    var last = _now();
    _timer = Timer.periodic(interval, (_) {
      final now = _now();
      final slept = now.difference(last) >= gap;
      last = now;
      if (slept) onWake();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
