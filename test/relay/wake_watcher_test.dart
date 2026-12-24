import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/relay/wake_watcher.dart';

void main() {
  test('睡了一觉醒来，3 秒内通知一次；平时不通知；停掉之后不再看', () {
    fakeAsync((async) {
      final start = DateTime(2026, 12, 24, 8);
      var asleep = Duration.zero;
      var wakes = 0;
      final watcher = WakeWatcher(
        onWake: () => wakes++,
        now: () => start.add(async.elapsed + asleep),
      )..start();
      watcher.start(); // 重复调用不会通知两次

      async.elapse(const Duration(minutes: 10));
      expect(wakes, 0);

      // 睡眠期间定时器不走，只有墙上时间往前跳
      asleep += const Duration(hours: 8);
      async.elapse(const Duration(seconds: 3));
      expect(wakes, 1);
      async.elapse(const Duration(minutes: 10));
      expect(wakes, 1);

      // 系统时间被往回拨不算
      asleep -= const Duration(hours: 1);
      async.elapse(const Duration(minutes: 1));
      expect(wakes, 1);

      watcher.stop();
      asleep += const Duration(hours: 8);
      async.elapse(const Duration(minutes: 1));
      expect(wakes, 1);
    });
  });
}
