// Windows 原生层没有单元测试，这里只守住几件改错了不容易发现的事。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/window_memory.dart';

void main() {
  String read(String name) => File('windows/runner/$name').readAsStringSync();

  test('先换成普通权限，再占单实例锁，再读数据', () {
    final main = read('main.cpp');
    final steps = [
      'RelaunchUnelevated(command_line',
      '::CreateMutexW(',
      'LoadWindowPlacement()',
      'window.Create(',
    ].map(main.indexOf).toList();
    expect(steps, everyElement(greaterThan(0)));
    expect(steps, [...steps]..sort());
  });

  test('界面线程和窗口线程分开', () {
    expect(read('main.cpp'), contains('UIThreadPolicy::RunOnSeparateThread'));
  });

  test('最小尺寸和 Dart 那边一致', () {
    final placement = read('window_placement.cpp');
    expect(
      placement,
      contains('kMinWidth = ${kMinWindowSize.width.toInt()};'),
    );
    expect(
      placement,
      contains('kMinHeight = ${kMinWindowSize.height.toInt()};'),
    );
  });

  test('每个 .cpp 都加进了 CMakeLists.txt', () {
    final list = read('CMakeLists.txt');
    for (final file in Directory('windows/runner').listSync()) {
      final name = file.uri.pathSegments.last;
      if (name.endsWith('.cpp')) expect(list, contains('"$name"'));
    }
  });

  test('Dart 调用的原生方法，启动程序里都有', () {
    final runner = read('flutter_window.cpp');
    for (final method in [
      'flash',
      'defaultAudioDevices',
      'beforeTrayMenu',
      'afterTrayMenu',
      'setTitleBar',
    ]) {
      expect(runner, contains('method_name() == "$method"'));
    }
  });

  test('快捷方式不直接用 whisper.exe 的图标，旧名字的 .ico 不删', () {
    final script = File('packaging/windows/installer.iss').readAsStringSync();
    final shortcuts = script
        .split('\n')
        .where((l) => l.startsWith('Name: ') && l.contains('MyAppExeName}"'))
        .toList();
    expect(shortcuts, hasLength(2));
    expect(
      shortcuts,
      everyElement(contains(r'IconFilename: "{app}\{#MyIconFile}"')),
    );
    expect(script, contains('GetMD5OfFile(MyIconSource)'));
    expect(script, isNot(contains('[InstallDelete]')));
  });
}
