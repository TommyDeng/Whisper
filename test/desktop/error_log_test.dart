import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/error_log.dart';

void main() {
  late Directory root;
  late Directory logs;
  late DateTime now;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('whisper_log_');
    logs = Directory('${root.path}/logs');
    now = DateTime(2026, 12, 24, 9);
  });

  tearDown(() => root.delete(recursive: true));

  ErrorLog newLog({int maxFileBytes = 256 * 1024}) => ErrorLog(
    directory: () async => logs,
    version: () async => '1.2.3',
    maxFileBytes: maxFileBytes,
    now: () => now,
  );

  Future<String> readAll() async {
    final text = StringBuffer();
    for (final file in logs.listSync().whereType<File>()) {
      text.write(await file.readAsString());
    }
    return text.toString();
  }

  /// 说明文字里带着绝不能写进日志的东西。
  const secret = '绝密正文 turn:1.2.3.4 key=abc C:/用户/小明/合同.pdf';

  test('写时间、版本、错误类型和调用栈，不写异常自带的说明文字', () async {
    final log = newLog();
    final errors = <Object>[
      StateError(secret),
      const FormatException(secret, secret),
      const FileSystemException(secret, secret),
      ArgumentError.value(secret, secret, secret),
      secret, // 直接 throw 一个字符串
      FlutterError(secret),
    ];
    for (final error in errors) {
      try {
        throw error;
      } catch (caught, stack) {
        await log.record(caught, stack);
      }
    }
    final text = await readAll();
    expect(text, contains('2026-12-24T09:00:00.000 1.2.3 StateError\n#0 '));
    for (final type in ['FormatException', 'FileSystemException', 'ArgumentError', 'String', 'FlutterError']) {
      expect(text, contains(' 1.2.3 $type\n'));
    }
    expect(text, contains('error_log_test.dart'));
    for (final word in ['绝密', 'turn:', 'key=', '小明', '合同']) {
      expect(text, isNot(contains(word)));
    }
  });

  test('调用栈里混进的别的文字不写，本机路径只留文件名', () async {
    final log = newLog();
    await log.record(
      StateError('x'),
      StackTrace.fromString(
        '$secret\n'
        '#0      Foo.bar (package:whisper/foo.dart:1:2)\n'
        '#1      main (file:///C:/Users/xiaoming/src/main.dart:3:4)\n'
        '#2      other (/home/xiaoming/src/other.dart:5:6)\n'
        '<asynchronous suspension>\n'
        '  $secret\n',
      ),
    );
    final text = await readAll();
    expect(text, contains('#0      Foo.bar (package:whisper/foo.dart:1:2)'));
    expect(text, contains('#1      main (main.dart:3:4)'));
    expect(text, contains('#2      other (other.dart:5:6)'));
    expect(text, contains('<asynchronous suspension>'));
    expect(text, isNot(contains('绝密')));
    expect(text, isNot(contains('xiaoming')));
  });

  test('总共不超过上限的两倍，留下的是最近的', () async {
    final log = newLog(maxFileBytes: 4000);
    for (var i = 0; i < 200; i++) {
      now = now.add(const Duration(minutes: 2));
      await log.record(StateError('x'), StackTrace.fromString('#0      f$i (package:a/a.dart:1:1)'));
    }
    final files = logs.listSync().whereType<File>().toList();
    expect(files, hasLength(2));
    final total = files.fold<int>(0, (sum, file) => sum + file.lengthSync());
    expect(total, inInclusiveRange(4000, 8000));
    expect(await readAll(), contains(' f199 '));
    expect(await readAll(), isNot(contains(' f0 ')));
  });

  test('同一个错误一分钟内只写一次', () async {
    final log = newLog();
    final stack = StackTrace.fromString('#0      f (package:a/a.dart:1:1)');
    for (var i = 0; i < 50; i++) {
      await log.record(StateError('$i'), stack);
    }
    expect('StateError'.allMatches(await readAll()), hasLength(1));
    now = now.add(const Duration(minutes: 2));
    await log.record(StateError('x'), stack);
    expect('StateError'.allMatches(await readAll()), hasLength(2));
  });

  test('写不进去也不抛异常；清除后文件没了，还能继续写', () async {
    final broken = ErrorLog(
      directory: () async => throw StateError('x'),
      version: () async => throw StateError('x'),
    );
    await broken.record(StateError('x'), StackTrace.current);

    final log = newLog();
    await log.record(StateError('x'), StackTrace.current);
    expect(logs.existsSync(), isTrue);
    await log.clear();
    expect(logs.existsSync(), isFalse);
    await log.record(StateError('x'), StackTrace.current);
    expect(await readAll(), contains('StateError'));
  });

  test('install：框架报的错和没人接住的异步错误都会写，原来的处理照旧', () async {
    final onFlutter = FlutterError.onError;
    final onPlatform = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = onFlutter;
      PlatformDispatcher.instance.onError = onPlatform;
    });
    final presented = <Object>[];
    FlutterError.onError = (details) => presented.add(details.exception);
    PlatformDispatcher.instance.onError = null;

    final log = newLog()..install();
    FlutterError.reportError(
      FlutterErrorDetails(exception: StateError(secret), stack: StackTrace.current),
    );
    FlutterError.reportError(
      FlutterErrorDetails(exception: RangeError(secret), silent: true),
    );
    expect(presented, hasLength(2));
    final handled = PlatformDispatcher.instance.onError!(
      TimeoutException(secret),
      StackTrace.current,
    );
    expect(handled, isFalse);

    await log.record(UnsupportedError('x'), null); // 排在前两条之后写完
    final text = await readAll();
    expect(text, contains('StateError'));
    expect(text, contains('TimeoutException'));
    expect(text, isNot(contains('RangeError')));
    expect(text, isNot(contains('绝密')));
  });
}
