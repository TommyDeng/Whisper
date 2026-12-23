import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// 在后台 isolate 里增量计算 BLAKE2b，不占界面线程。
///
/// 一次只能有一个操作在进行（上一个的 Future 完成后再调下一个）。
/// 用完必须调 [finish] 或 [close]，否则后台 isolate 一直留着。
class BackgroundHash {
  BackgroundHash._(this._replies);

  static Future<BackgroundHash> start({required int hashLength}) async {
    final replies = ReceivePort();
    final hash = BackgroundHash._(replies);
    replies.listen(hash._onReply);
    final ready = hash._pending = Completer<Object?>();
    try {
      await Isolate.spawn(
        _work,
        (replies.sendPort, hashLength),
        onExit: replies.sendPort,
        debugName: 'whisper-hash',
      );
    } catch (_) {
      replies.close();
      rethrow;
    }
    hash._commands = await ready.future as SendPort;
    return hash;
  }

  final ReceivePort _replies;
  late final SendPort _commands;
  Completer<Object?>? _pending;
  void Function()? _onRead;
  Object? _abortedBy;
  bool _closed = false;

  Future<void> add(Uint8List bytes) => _request(bytes);

  /// 把整个文件接在后面。每读一段调用一次 [onRead]，它抛异常就中止并原样抛出。
  Future<void> addFile(File file, {void Function()? onRead}) async {
    _onRead = onRead;
    try {
      await _request(file.path);
    } finally {
      _onRead = null;
    }
  }

  /// 返回到目前为止全部内容的哈希，并结束后台 isolate。
  Future<Uint8List> finish() async {
    final hash = await _request(_Command.finish) as Uint8List;
    _closed = true;
    return hash;
  }

  /// 不要结果，直接结束。可以重复调用，也可以在 [finish] 之后调用。
  void close() {
    if (_closed) return;
    _closed = true;
    _commands.send(_Command.stop);
  }

  Future<Object?> _request(Object message) {
    if (_closed) throw StateError('已经结束');
    if (_pending != null) throw StateError('上一个操作还没完成');
    final pending = _pending = Completer<Object?>();
    _commands.send(message);
    return pending.future;
  }

  void _onReply(Object? reply) {
    if (reply == _Reply.progress) {
      if (_abortedBy != null) return;
      try {
        _onRead?.call();
      } catch (error) {
        _abortedBy = error;
        close();
      }
      return;
    }
    final pending = _pending;
    _pending = null;
    if (reply == null) {
      // isolate 已退出
      _closed = true;
      _replies.close();
      pending?.completeError(_abortedBy ?? StateError('后台计算意外结束'));
    } else if (_abortedBy != null) {
      // 中止时后台可能刚好读完了，也按中止算
      pending?.completeError(_abortedBy!);
    } else if (reply is _Failed) {
      pending?.completeError(reply.error);
    } else {
      pending?.complete(reply);
    }
  }

  static const int _readSize = 1024 * 1024;

  static void _work((SendPort, int) args) {
    final (replies, hashLength) = args;
    final sink = Blake2b(hashLengthInBytes: hashLength).newHashSink();
    final commands = ReceivePort();
    var stopped = false;

    Future<void> readFile(String path) async {
      final file = await File(path).open();
      try {
        final buffer = Uint8List(_readSize);
        while (!stopped) {
          final read = await file.readInto(buffer);
          if (read <= 0) return;
          sink.add(Uint8List.sublistView(buffer, 0, read));
          replies.send(_Reply.progress);
        }
      } finally {
        await file.close();
      }
      throw StateError('已中止');
    }

    commands.listen((message) async {
      try {
        switch (message) {
          case final Uint8List bytes:
            sink.add(bytes);
            replies.send(_Reply.done);
          case final String path:
            await readFile(path);
            replies.send(_Reply.done);
          case _Command.finish:
            commands.close();
            sink.close();
            replies.send(Uint8List.fromList((await sink.hash()).bytes));
          case _Command.stop:
            stopped = true;
            commands.close();
        }
      } catch (error) {
        replies.send(_Failed(error));
      }
    });
    replies.send(commands.sendPort);
  }
}

enum _Command { finish, stop }

enum _Reply { progress, done }

class _Failed {
  const _Failed(this.error);

  final Object error;
}
