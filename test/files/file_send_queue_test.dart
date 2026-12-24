import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/contact/contact.dart';
import 'package:whisper/files/file_send_queue.dart';

Contact _contact(String id) => Contact(
  deviceId: id,
  name: id,
  x25519PublicKeyBase64: '',
  ed25519PublicKeyBase64: '',
  safetyCode: '',
  isVerified: false,
  createdAt: 1,
  lastMessageTime: 1,
  sessionId: 'session-$id',
  peerRole: 'a',
);

void main() {
  final bob = _contact('bob');
  final eve = _contact('eve');
  late List<(QueuedFile, Completer<String?>)> started;
  late Set<String> online;
  late bool directBusy;
  late FileSendQueue queue;

  setUp(() {
    started = [];
    online = {bob.sessionId, eve.sessionId};
    directBusy = false;
    queue = FileSendQueue(
      send: (item) {
        final done = Completer<String?>();
        started.add((item, done));
        return done.future;
      },
      directBusy: () => directBusy,
      peerOnline: online.contains,
      onChanged: (_) {},
    );
  });

  void add(Contact contact, List<String> names, {bool viaRelay = false}) =>
      queue.add(contact, [
        for (final name in names) (file: File(name), name: name, size: 1),
      ], viaRelay: viaRelay);
  List<String> names() => [for (final (item, _) in started) item.name];
  List<String> waiting(Contact contact) => [
    for (final item in queue.waiting(contact.sessionId)) item.name,
  ];
  Future<void> finish(int index, [String? code]) async {
    started[index].$2.complete(code);
    await pumpEventQueue();
  }

  test('直传一次一个，按先后，跨联系人也排队', () async {
    add(bob, ['1', '2']);
    add(eve, ['3']);
    expect(names(), ['1']);
    expect(waiting(bob), ['2']);
    expect(waiting(eve), ['3']);
    await finish(0);
    expect(names(), ['1', '2']);
    await finish(1);
    expect(names(), ['1', '2', '3']);
  });

  test('一个抛错，后面的照常发', () async {
    add(bob, ['1', '2']);
    started[0].$2.completeError(StateError('坏了'));
    await pumpEventQueue();
    expect(names(), ['1', '2']);
  });

  test('排队中的可以取消', () async {
    add(bob, ['1', '2', '3']);
    expect(queue.cancel(queue.waiting(bob.sessionId).first.id), isTrue);
    expect(queue.cancel('没有这个'), isFalse);
    await finish(0);
    expect(names(), ['1', '3']);
  });

  test('有来传占着通道时等着，空出来再发', () {
    directBusy = true;
    add(bob, ['1']);
    expect(names(), isEmpty);
    directBusy = false;
    queue.pump();
    expect(names(), ['1']);
  });

  test('直连建不起来：同一批只问一次；不挡别人的文件；同意后走中转', () async {
    add(bob, ['1', '2', '3']);
    add(eve, ['4']);
    await finish(0, 'no-direct');
    expect(names(), ['1', '4']);
    final asked = queue.ask(bob.sessionId);
    expect([for (final item in asked) item.name], ['1', '2', '3']);
    expect(asked.first.confirmReason, 'no-direct');
    // 还没答完，不再问第二次
    expect(queue.ask(bob.sessionId), isEmpty);

    final back = queue.answer(asked, relay: asked.sublist(0, 2));
    expect([for (final item in back) item.name], ['3']);
    expect(waiting(bob), ['2']);
    expect(started.last.$1.name, '1');
    expect(started.last.$1.viaRelay, isTrue);
  });

  test('排队期间对方下线：等用户确认；没问之前又上线就照常直传', () async {
    add(bob, ['1', '2']);
    online.remove(bob.sessionId);
    await finish(0);
    expect(names(), ['1']);
    expect(queue.waiting(bob.sessionId).single.confirmReason, 'offline');
    online.add(bob.sessionId);
    queue.pump();
    expect(names(), ['1', '2']);
    expect(started.last.$1.viaRelay, isFalse);
  });

  test('在线却发不出去：不反复自动重试，等用户决定', () async {
    add(bob, ['1']);
    await finish(0, 'offline');
    queue.pump();
    expect(names(), ['1']);
    expect(queue.ask(bob.sessionId), hasLength(1));
  });

  test('对方正忙：过一会儿自动再试，期间先发给别人', () {
    fakeAsync((async) {
      add(bob, ['1']);
      add(eve, ['2']);
      started[0].$2.complete('busy');
      async.flushMicrotasks();
      expect(names(), ['1', '2']);
      expect(queue.waiting(bob.sessionId).single.waitingForPeer, isTrue);
      started[1].$2.complete(null);
      async.elapse(const Duration(seconds: 5));
      expect(names(), ['1', '2', '1']);
    });
  });

  test('删除联系人：排队的清掉，正在发的失败后也不再回来', () async {
    add(bob, ['1', '2']);
    queue.removeSession(bob.sessionId);
    await finish(0, 'offline');
    expect(waiting(bob), isEmpty);
    expect(names(), ['1']);
  });

  test('退出应用后不再开始新的', () async {
    add(bob, ['1', '2']);
    queue.stop();
    await finish(0);
    add(bob, ['3']);
    expect(names(), ['1']);
  });
}
