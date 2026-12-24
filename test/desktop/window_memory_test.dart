import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/window_memory.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('window_manager');

  late Directory directory;
  late File file;
  // 假窗口
  late Size size;
  late bool maximized;
  late bool fullScreen;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('whisper_window_');
    file = File('${directory.path}/window.json');
    size = const Size(1280, 720);
    maximized = fullScreen = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isMaximized':
          return maximized;
        case 'isFullScreen':
          return fullScreen;
        case 'maximize':
          maximized = true;
        case 'getBounds':
          return {'x': 0.0, 'y': 0.0, 'width': size.width, 'height': size.height};
        case 'setBounds':
          final arguments = call.arguments as Map;
          size = Size(
            arguments['width'] as double,
            arguments['height'] as double,
          );
      }
      return null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  WindowMemory newMemory() => WindowMemory(() async => file);

  /// 窗口变成这样，然后退出。
  Future<void> change(WindowMemory memory, void Function() update) async {
    update();
    memory.changed();
    await memory.flush();
  }

  /// 重新打开应用。
  Future<void> reopen() async {
    size = const Size(1280, 720);
    maximized = false;
    await newMemory().restore();
  }

  test('记住大小和最大化；最大化时记的是还原后的大小', () async {
    await reopen();
    expect(size, const Size(1280, 720), reason: '没记过就用默认大小');

    final memory = newMemory();
    await change(memory, () => size = const Size(900, 640));
    await reopen();
    expect(size, const Size(900, 640));
    expect(maximized, isFalse);

    await change(memory, () {
      size = const Size(1920, 1040);
      maximized = true;
    });
    await reopen();
    expect(size, const Size(900, 640));
    expect(maximized, isTrue);
  });

  test('全屏看图时的大小不记', () async {
    final memory = newMemory();
    await change(memory, () => size = const Size(900, 640));
    await change(memory, () {
      size = const Size(1920, 1080);
      fullScreen = true;
    });
    await reopen();
    expect(size, const Size(900, 640));
  });

  test('太小的按最小尺寸，坏掉的文件当作没记过', () async {
    await file.writeAsString('{"width":10,"height":10,"maximized":false}');
    await reopen();
    expect(size, kMinWindowSize);
    for (final bad in ['', '[]', '{"width":"x"}', '{"width":-1,"height":600,"maximized":true}']) {
      await file.writeAsString(bad);
      await reopen();
      expect(size, const Size(1280, 720), reason: bad);
      expect(maximized, isFalse, reason: bad);
    }
  });
}
