import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/appearance.dart';
import 'package:whisper/desktop/window_attention.dart';

void main() {
  late Directory directory;
  late File file;
  final titleBar = <ThemeMode>[];

  setUp(() {
    directory = Directory.systemTemp.createTempSync('whisper_appearance_');
    file = File('${directory.path}/appearance');
    titleBar.clear();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Appearance create() => Appearance(
    file: () async => file,
    titleBar: (mode) async => titleBar.add(mode),
  );

  test('三个选项都记得住，重开后标题栏也设好', () async {
    for (final mode in ThemeMode.values) {
      titleBar.clear();
      final appearance = create();
      final saved = appearance.choose(mode);
      expect(appearance.value, mode, reason: '不等写完就换');
      expect(titleBar, [mode]);
      expect(await saved, isTrue);

      titleBar.clear();
      final reopened = create();
      await reopened.load();
      expect(reopened.value, mode);
      // 跟随系统时标题栏本来就对，不用设
      expect(titleBar, mode == ThemeMode.system ? isEmpty : [mode]);
    }
  });

  test('没有文件、内容不对、读不了，都是深色，标题栏也设成深色', () async {
    Future<ThemeMode> read() async {
      titleBar.clear();
      final appearance = create();
      expect(appearance.value, ThemeMode.dark, reason: '还没读完也是深色');
      await appearance.load();
      expect(titleBar, [ThemeMode.dark]);
      return appearance.value;
    }

    expect(await read(), ThemeMode.dark);
    for (final bad in ['', 'blue', 'Dark dark']) {
      file.writeAsStringSync(bad);
      expect(await read(), ThemeMode.dark, reason: bad);
    }
    file.writeAsBytesSync([0xff, 0xfe, 0x00]);
    expect(await read(), ThemeMode.dark);
    file.deleteSync();
    Directory(file.path).createSync();
    expect(await read(), ThemeMode.dark);
  });

  test('文件里写着跟随系统：还是跟随系统，不碰标题栏', () async {
    file.writeAsStringSync('system');
    final appearance = create();
    await appearance.load();
    expect(appearance.value, ThemeMode.system);
    expect(titleBar, isEmpty);
  });

  test('连着换几次，留下的是最后一次', () async {
    final appearance = create();
    await Future.wait([
      appearance.choose(ThemeMode.dark),
      appearance.choose(ThemeMode.light),
      appearance.choose(ThemeMode.system),
      appearance.choose(ThemeMode.dark),
    ]);
    expect(file.readAsStringSync(), 'dark');
  });

  test('存不下、标题栏设不成，都照样换', () async {
    final appearance = Appearance(
      file: () async => throw const FileSystemException('x'),
      titleBar: (_) async => throw MissingPluginException(),
    );
    await appearance.load();
    expect(appearance.value, ThemeMode.dark);
    expect(await appearance.choose(ThemeMode.light), isFalse);
    expect(appearance.value, ThemeMode.light);
  });

  testWidgets('Windows 的标题栏交给原生层', (tester) async {
    final calls = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      kDesktopChannel,
      (call) async => calls.add((call.method, call.arguments)),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        kDesktopChannel,
        null,
      ),
    );
    for (final mode in ThemeMode.values) {
      await setWindowsTitleBar(mode);
    }
    expect(calls, [
      ('setTitleBar', 'system'),
      ('setTitleBar', 'light'),
      ('setTitleBar', 'dark'),
    ]);
  });

  testWidgets('Linux 改回跟随系统后，系统变了标题栏跟着变；选了一种就不跟', (tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    void system(Brightness brightness) =>
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
    final set = <Brightness>[];
    final bar = LinuxTitleBar(setBrightness: (value) async => set.add(value));
    addTearDown(() => tester.binding.removeObserver(bar));

    system(Brightness.light);
    await bar.apply(ThemeMode.dark);
    system(Brightness.dark);
    system(Brightness.light);
    expect(set, [Brightness.dark]);
    await bar.apply(ThemeMode.system);
    system(Brightness.dark);
    expect(set, [Brightness.dark, Brightness.light, Brightness.dark]);
  });
}
