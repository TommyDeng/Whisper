import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/tray_menu.dart';
import 'package:whisper/desktop/window_attention.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final log = <String>[];
  Completer<void>? menu;

  void native(Future<Object?> Function(MethodCall call)? handler) =>
      messenger.setMockMethodCallHandler(kDesktopChannel, handler);

  final tray = TrayMenu(
    popUp: () {
      log.add('弹出');
      return (menu = Completer<void>()).future;
    },
  );

  setUp(() {
    log.clear();
    native((call) async => log.add(call.method));
    addTearDown(() => native(null));
  });

  test('先设前台再弹，收起后补一条空消息', () async {
    final done = tray.show();
    await pumpEventQueue();
    expect(log, ['beforeTrayMenu', '弹出']);
    menu!.complete();
    await done;
    expect(log, ['beforeTrayMenu', '弹出', 'afterTrayMenu']);
  });

  test('原生调用失败也照样弹；弹菜单失败后还能再弹', () async {
    native((call) async => throw PlatformException(code: 'x'));
    for (var i = 0; i < 2; i++) {
      final done = tray.show();
      await pumpEventQueue();
      expect(log, ['弹出']);
      log.clear();
      menu!.completeError(StateError('弹不出来'));
      await done;
    }
  });

  test('菜单开着时再右键：先收起，等它返回后重新弹一次', () async {
    final done = tray.show();
    await pumpEventQueue();
    log.clear();
    await tray.show();
    expect(log, ['beforeTrayMenu']);
    log.clear();

    menu!.complete();
    await pumpEventQueue();
    expect(log, ['afterTrayMenu', 'beforeTrayMenu', '弹出']);
    menu!.complete();
    await done;
    expect(log.where((entry) => entry == '弹出'), hasLength(1));
  });
}
