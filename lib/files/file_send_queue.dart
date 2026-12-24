/// 发送文件的队列。放在聊天页之外：切走联系人、关掉聊天，队列照常走完。
///
/// 直传一次只能传一个，中转也一个接一个传；两条线互不等待。
/// 真正的传输由 [FileShareService] 提供的回调做，这里只管先后。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../contact/contact.dart';
import '../messaging/message_codec.dart';
import 'file_send_plan.dart';

/// 还没开始传的一个文件。
class QueuedFile {
  QueuedFile._({
    required this.contact,
    required this.file,
    required this.name,
    required this.size,
    required this._batch,
    required this._viaRelay,
  });

  final String id = MessageCodec.newMessageId();
  final Contact contact;
  final File file;
  final String name;
  final int size;

  /// 同一次按回车发出的文件同一个批号：要问用户时整批一起问。
  final int _batch;

  bool _viaRelay;
  String? _confirmReason;
  bool _wentOffline = false;
  bool _asking = false;
  bool _dropped = false;
  int _busyTries = 0;
  Timer? _rest;

  String get sessionId => contact.sessionId;

  /// 用户已经同意经服务器中转。
  bool get viaRelay => _viaRelay;

  /// 直传走不通，要用户同意才能改走中转：`offline` 或 `no-direct`。否则为 null。
  String? get confirmReason => _confirmReason;

  /// 对方正在传别的文件，过一会儿自动再试。
  bool get waitingForPeer => _rest != null;

  /// 对方正忙时还能再等：等够了就按失败处理。
  bool get canWaitForPeer => _busyTries < FileSendQueue.maxBusyTries;
}

class FileSendQueue {
  FileSendQueue({
    required this.send,
    required this.directBusy,
    required this.peerOnline,
    required this.onChanged,
    this.busyDelay = const Duration(seconds: 2),
  });

  /// 传一个文件，传完（成功、取消，或失败记录已经留给界面）返回 null；
  /// 返回 `offline` / `no-direct` 表示要问用户改走中转，`busy` 表示稍后再试。
  final Future<String?> Function(QueuedFile item) send;

  /// 直传通道被占着（正在传，或有来传等着接受）。
  final bool Function() directBusy;
  final bool Function(String sessionId) peerOnline;

  /// 一个会话里排队的文件有变化。
  final void Function(String sessionId) onChanged;

  /// 对方正忙时第一次等多久；之后每次加倍，最多一分钟。
  final Duration busyDelay;

  static const maxBusyTries = 12;
  static const _maxBusyDelay = Duration(minutes: 1);

  final _waiting = <QueuedFile>[];
  final _random = Random();
  QueuedFile? _direct;
  QueuedFile? _relay;
  int _batches = 0;
  bool _stopped = false;

  /// 一个会话里排队中和等用户同意的文件，按先后。
  List<QueuedFile> waiting(String sessionId) => [
    for (final item in _waiting)
      if (item.sessionId == sessionId) item,
  ];

  /// 把一批文件排进队尾。[viaRelay] 表示用户已经同意经服务器中转。
  void add(
    Contact contact,
    List<({File file, String name, int size})> files, {
    bool viaRelay = false,
  }) {
    if (_stopped || files.isEmpty) return;
    final batch = _batches++;
    for (final entry in files) {
      _waiting.add(
        QueuedFile._(
          contact: contact,
          file: entry.file,
          name: entry.name,
          size: entry.size,
          batch: batch,
          viaRelay: viaRelay,
        ),
      );
    }
    pump();
    onChanged(contact.sessionId);
  }

  /// 去掉一个还没开始传的文件；不在队里返回 false。
  bool cancel(String id) {
    final index = _waiting.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final item = _waiting.removeAt(index);
    _forget(item);
    onChanged(item.sessionId);
    return true;
  }

  /// 取出一个会话里等用户同意的文件去问用户；问完必须调 [answer]。
  /// 没有要问的，或上一次还没答完，返回空表。
  List<QueuedFile> ask(String sessionId) {
    final items = [
      for (final item in _waiting)
        if (item.sessionId == sessionId && item._confirmReason != null) item,
    ];
    if (items.any((item) => item._asking)) return const [];
    for (final item in items) {
      item._asking = true;
    }
    return items;
  }

  /// 用户答完了：[relay] 里的改走中转，其余的移出队列并返回，由调用方放回附件栏。
  List<QueuedFile> answer(
    List<QueuedFile> items, {
    List<QueuedFile> relay = const [],
  }) {
    final removed = <QueuedFile>[];
    for (final item in items) {
      item._asking = false;
      if (relay.contains(item)) {
        item
          .._viaRelay = true
          .._confirmReason = null;
      } else if (_waiting.remove(item)) {
        _forget(item);
        removed.add(item);
      }
    }
    pump();
    for (final sessionId in {for (final item in items) item.sessionId}) {
      onChanged(sessionId);
    }
    return removed;
  }

  /// 能开始的就开始。通道空出来、对方上线时也要调。
  void pump() {
    if (_stopped) return;
    for (final item in _waiting) {
      if (item._wentOffline && !item._asking && peerOnline(item.sessionId)) {
        // 还没问用户，对方又上线了：照常直传。
        item
          .._wentOffline = false
          .._confirmReason = null;
        onChanged(item.sessionId);
      }
    }
    if (_relay == null) {
      final next = _waiting
          .where((item) => item._viaRelay && item._confirmReason == null)
          .firstOrNull;
      if (next != null) {
        _relay = next;
        unawaited(_run(next, () => _relay = null));
      }
    }
    if (_direct != null || directBusy()) return;
    for (final item in [..._waiting]) {
      if (item._viaRelay || item._confirmReason != null || item._rest != null) {
        continue;
      }
      if (!peerOnline(item.sessionId)) {
        _needConfirm(item, 'offline');
        continue;
      }
      _direct = item;
      unawaited(_run(item, () => _direct = null));
      return;
    }
  }

  Future<void> _run(QueuedFile item, void Function() release) async {
    _waiting.remove(item);
    String? code;
    try {
      code = await send(item);
    } catch (_) {
      // 一个失败不影响后面的
    }
    release();
    if (code != null && !_stopped && !item._dropped) {
      _waiting.insert(0, item);
      if (code == 'busy') {
        _restThenRetry(item);
      } else {
        assert(canFallbackToRelay(code));
        _needConfirm(item, code);
      }
    }
    pump();
    onChanged(item.sessionId);
  }

  /// 同一批里剩下的直传多半也走不通，一起标上，只问用户一次。
  void _needConfirm(QueuedFile item, String reason) {
    final offline = !peerOnline(item.sessionId);
    for (final other in _waiting) {
      if (other._batch != item._batch || other._viaRelay) continue;
      other._rest?.cancel();
      other
        .._rest = null
        .._confirmReason = reason
        .._wentOffline = offline;
    }
    onChanged(item.sessionId);
  }

  void _restThenRetry(QueuedFile item) {
    final wait = busyDelay * pow(2, min(item._busyTries, 10)).toInt();
    item._busyTries++;
    // 加一点随机：两边同时互发时不会每次都撞上。
    final jitter = busyDelay * _random.nextDouble();
    item._rest = Timer((wait < _maxBusyDelay ? wait : _maxBusyDelay) + jitter, () {
      item._rest = null;
      pump();
      onChanged(item.sessionId);
    });
  }

  void _forget(QueuedFile item) {
    item
      .._dropped = true
      .._rest?.cancel()
      .._rest = null;
  }

  /// 去掉一个会话的全部排队（删除联系人时调用）。正在传的由调用方取消。
  void removeSession(String sessionId) =>
      _removeWhere((item) => item.sessionId == sessionId);

  /// 去掉全部排队（清空全部数据时调用）。
  void clear() => _removeWhere((_) => true);

  void _removeWhere(bool Function(QueuedFile item) test) {
    for (final item in [?_direct, ?_relay, ..._waiting].where(test)) {
      _forget(item);
    }
    _waiting.removeWhere(test);
  }

  /// 应用退出：不再开始新的传输。
  void stop() {
    _stopped = true;
    clear();
  }
}
