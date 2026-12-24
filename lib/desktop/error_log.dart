/// 没被接住的错误写进本机的日志文件，出问题时用户可以把文件发过来。
///
/// 只写时间、版本、错误类型和调用栈。异常自带的说明文字一律不写：里面可能有
/// 消息内容、文件名、地址或密钥。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class ErrorLog {
  ErrorLog({
    required Future<Directory> Function() directory,
    required Future<String> Function() version,
    this.maxFileBytes = 256 * 1024,
    DateTime Function()? now,
  }) : _locate = directory,
       _readVersion = version,
       _now = now ?? DateTime.now;

  final Future<Directory> Function() _locate;
  final Future<String> Function() _readVersion;
  final DateTime Function() _now;

  /// 一个文件的上限。写满后改名成旧文件、另起一个，所以总共不超过它的两倍。
  final int maxFileBytes;

  static const _current = 'error.log';
  static const _previous = 'error.old.log';

  /// 同一个错误在这段时间里只写一次：画面每一帧都报的错会很快把别的挤掉。
  static const _repeatAfter = Duration(minutes: 1);
  static const _maxFrames = 60;
  static const _maxFrameLength = 300;

  final _lastSeen = <String, DateTime>{};
  late final Future<String> _version = _readVersion().catchError(
    (Object _) => '?',
  );
  Future<void> _writing = Future.value();

  /// 接上框架和运行时的“没人接住的错误”。原来的处理（打印到控制台）照旧。
  void install() {
    final present = FlutterError.onError;
    FlutterError.onError = (details) {
      present?.call(details);
      if (!details.silent) unawaited(record(details.exception, details.stack));
    };
    final previous = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(record(error, stack));
      return previous?.call(error, stack) ?? false;
    };
  }

  /// 日志所在的文件夹；还没有就建一个。
  Future<Directory> directory() async =>
      (await _locate()).create(recursive: true);

  /// 写一条。不会抛异常：写不进去就算了。
  Future<void> record(Object error, StackTrace? stack) {
    final now = _now();
    final entry = '${error.runtimeType}\n${_frames(stack)}';
    final last = _lastSeen[entry];
    if (last != null && now.difference(last).abs() < _repeatAfter) {
      return _writing;
    }
    if (_lastSeen.length >= 100) _lastSeen.clear();
    _lastSeen[entry] = now;
    return _queue(() async {
      await _append('${now.toIso8601String()} ${await _version} $entry\n');
    });
  }

  /// 删掉全部日志（清除全部数据时调用）。
  Future<void> clear() {
    _lastSeen.clear();
    return _queue(() async {
      final directory = await _locate();
      if (await directory.exists()) await directory.delete(recursive: true);
    });
  }

  /// 一个接一个做，免得两条同时写、或者写的时候正在换文件。
  Future<void> _queue(Future<void> Function() action) =>
      _writing = _writing.then((_) => action()).catchError((Object _) {});

  Future<void> _append(String text) async {
    final folder = (await directory()).path;
    final file = File(p.join(folder, _current));
    final size = await file.exists() ? await file.length() : 0;
    // 帧里只有代码位置和函数名，几乎都是 ASCII；按最坏的 3 字节一个字符估
    if (size > 0 && size + text.length * 3 > maxFileBytes) {
      final old = File(p.join(folder, _previous));
      if (await old.exists()) await old.delete();
      await file.rename(old.path);
    }
    await file.writeAsString(text, mode: FileMode.append, flush: true);
  }

  static final _frame = RegExp(r'^#\d+\s+\S.*$');
  static final _localPath = RegExp(r'\((?:file:|[A-Za-z]:[\\/]|/)[^()]*[\\/]');

  /// 只留形如 `#0  函数 (位置)` 的行。调用栈对象可以是任意文字拼出来的，
  /// 别的行都不要；本机路径只留文件名，不带用户名。
  static String _frames(StackTrace? stack) {
    if (stack == null) return '';
    final frames = StringBuffer();
    var count = 0;
    for (final line in stack.toString().split('\n')) {
      final frame = line.trimRight();
      if (!_frame.hasMatch(frame) && frame != '<asynchronous suspension>') {
        continue;
      }
      if (++count > _maxFrames) break;
      final clean = frame.replaceAll(_localPath, '(');
      frames.writeln(
        clean.length > _maxFrameLength
            ? clean.substring(0, _maxFrameLength)
            : clean,
      );
    }
    return frames.toString();
  }
}
