// 退出顺序：先收尾（挂断通话），再拆窗口。反过来的话，带着没关的通话连接退出会崩溃。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/app_window.dart';
import 'package:whisper/ui/ui_focus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final log = <String>[];

  setUp(() {
    log.clear();
    for (final name in ['window_manager', 'tray_manager']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        log.add('$name.${call.method}');
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(MethodChannel(name), null),
      );
    }
  });

  test('收尾做完才拆窗口', () async {
    final gate = Completer<void>();
    final window = AppWindow(
      UiFocus(),
      beforeQuit: () async {
        await gate.future;
        log.add('beforeQuit');
      },
    );
    final quit = window.quit();
    await pumpEventQueue();
    expect(log, isEmpty);

    gate.complete();
    await quit;
    expect(log.first, 'beforeQuit');
    expect(log.last, 'window_manager.destroy');
  });

  test('收尾失败也照样退出', () async {
    final window = AppWindow(
      UiFocus(),
      beforeQuit: () async => throw StateError('x'),
    );
    await window.quit();
    expect(log.last, 'window_manager.destroy');
  });
}
