import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/update/app_update.dart';
import 'package:whisper/update/update_checker.dart';

void main() {
  test('启动 30 秒后查一次，之后每天一次；有新版本才通知，且只通知一次', () {
    fakeAsync((async) {
      String? latest = '1.0.12';
      var checks = 0;
      var notified = 0;
      final checker = UpdateChecker(
        latestVersion: () async {
          checks++;
          return latest;
        },
        currentVersion: () async => '1.0.12',
      )..addListener(() => notified++);
      checker
        ..start()
        ..start();

      async.elapse(const Duration(seconds: 29));
      expect(checks, 0);
      async.elapse(const Duration(seconds: 1));
      expect(checks, 1);
      expect(checker.available, isNull);

      latest = '1.0.13';
      async.elapse(const Duration(hours: 24));
      expect(checker.available, '1.0.13');
      async.elapse(const Duration(hours: 24));
      expect(checks, 3);
      expect(notified, 1);

      checker.dispose();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('没查到时一小时后再试，已知的新版本不会消失', () {
    fakeAsync((async) {
      final answers = <String?>[null, '2.0.0', null];
      final checker = UpdateChecker(
        latestVersion: () async => answers.removeAt(0),
        currentVersion: () async => '1.0.12',
      )..start();
      async.elapse(const Duration(seconds: 30));
      expect(checker.available, isNull);
      async.elapse(const Duration(hours: 1));
      expect(checker.available, '2.0.0');
      async.elapse(const Duration(hours: 24));
      expect(answers, isEmpty);
      expect(checker.available, '2.0.0');
      checker.dispose();
    });
  });

  test('下载中途没有数据了：超时抛出，不会一直等', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = await Directory.systemTemp.createTemp('whisper-stall-');
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    server.listen((request) async {
      request.response
        ..contentLength = 1000
        ..bufferOutput = false
        ..add(List.filled(10, 1));
      await request.response.flush(); // 之后不再发，也不关
    });
    final http = IoUpdateHttp(stallTimeout: const Duration(milliseconds: 200));
    final uri = Uri.parse('http://127.0.0.1:${server.port}/x');
    await expectLater(
      http.download(uri, File('${dir.path}/x')),
      throwsA(isA<TimeoutException>()),
    );
    await expectLater(http.getBytes(uri), throwsA(isA<TimeoutException>()));
  });
}
