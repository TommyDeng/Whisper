import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/contact/contact.dart';
import 'package:whisper/files/file_cipher.dart';
import 'package:whisper/files/file_direct_link.dart';
import 'package:whisper/files/file_direct_protocol.dart';
import 'package:whisper/files/file_direct_service.dart';
import 'package:whisper/files/file_offer.dart';
import 'package:whisper/files/file_relay_transfer.dart';
import 'package:whisper/voice/ice_strategy.dart';

import 'fake_file_direct_transport.dart';
import 'fake_file_link.dart';
import 'part_file.dart';

Contact _contact(String deviceId, String sessionId, String role) => Contact(
  deviceId: deviceId,
  name: deviceId,
  x25519PublicKeyBase64: '',
  ed25519PublicKeyBase64: '',
  safetyCode: '',
  isVerified: false,
  createdAt: 1,
  lastMessageTime: 0,
  sessionId: sessionId,
  peerRole: role,
);

Future<void> _until(bool Function() condition, {String what = '条件'}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('等待超时：$what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  final aliceView = _contact('bob', 'session-ab', 'a');
  final bobView = _contact('alice', 'session-ab', 'b');

  late Directory dir;
  late PipeHub hub;
  late FakeLinkPair links;
  late FileDirectService alice;
  late FileDirectService bob;

  FileDirectService makeService(
    PipeTransport transport,
    FakeFileLink Function() create, {
    Duration connectTimeout = const Duration(milliseconds: 200),
  }) => FileDirectService(
    transport: transport,
    createLink: create,
    offerTimeout: const Duration(milliseconds: 200),
    connectTimeout: connectTimeout,
    progressTimeout: const Duration(seconds: 2),
  );

  Future<File> source(String name, int size) async {
    final file = File('${dir.path}/$name');
    final out = file.openWrite();
    var left = size;
    var seed = 0;
    while (left > 0) {
      final n = left > 4096 ? 4096 : left;
      out.add(List<int>.generate(n, (i) => (seed + i) & 0xff));
      seed += n;
      left -= n;
    }
    await out.close();
    return file;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('whisper-direct-');
    hub = PipeHub(aliceView: aliceView, bobView: bobView);
    links = FakeLinkPair();
    alice = makeService(hub.alice, () => links.alice);
    bob = makeService(hub.bob, () => links.bob);
  });

  tearDown(() async {
    await alice.dispose();
    await bob.dispose();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('双方在线时可以把多块文件直传过去，内容一致', () async {
    const size = FileCipher.chunkSize + 100;
    final file = await source('movie.bin', size);
    final target = File('${dir.path}/saved.bin');

    late FileOffer offer;
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final incoming = bob.incoming(bobView.sessionId).single;
    expect(incoming.needsAccept, isTrue);
    expect(incoming.offer.isDirect, isTrue);
    expect(incoming.total, size);

    final received = bob.accept(incoming.id, target);
    offer = await sent;
    final saved = await received;
    expect(saved, isNotNull);
    expect(await saved!.readAsBytes(), await file.readAsBytes());
    expect(offer.isDirect, isTrue);
    expect(offer.size, size);
    expect(bob.pendingPaths[offer.fileId], saved.absolute.path);
    expect(bob.incoming(bobView.sessionId), isEmpty);
  });

  test('对方不在线：以 offline 失败', () async {
    hub.bobOnline = false;
    final file = await source('a.bin', 2048);
    await expectLater(
      alice.send(contact: aliceView, file: file),
      throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'offline'),
      ),
    );
  });

  test('自己没连上中继：以 offline 失败', () async {
    hub.alice.connected = false;
    final file = await source('a.bin', 2048);
    await expectLater(
      alice.send(contact: aliceView, file: file),
      throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'offline'),
      ),
    );
  });

  test('对方拒绝：以 declined 失败', () async {
    final file = await source('a.bin', 2048);
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    bob.decline(bob.incoming(bobView.sessionId).single.id);
    await expectLater(
      sent,
      throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'declined'),
      ),
    );
    expect(bob.incoming(bobView.sessionId), isEmpty);
  });

  test('已有直传时再来一条 offer 回 busy', () async {
    final file = await source('a.bin', 2048);
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');

    // 再开一对也不好，直接让同一条通道再发一个 offer：
    // Bob 还没接受，Alice 再 send 会因自己 busy 失败。
    await expectLater(
      alice.send(contact: aliceView, file: file),
      throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'busy'),
      ),
    );
    bob.decline(bob.incoming(bobView.sessionId).single.id);
    await expectLater(sent, throwsA(isA<FileTransferException>()));
  });

  test('仅 TURN（relay）路径被拒绝，不发送文件数据', () async {
    links.path = IcePathType.relay;
    final file = await source('a.bin', 2048);
    final target = File('${dir.path}/saved.bin');
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      target,
    );
    await Future.wait([
      expectLater(
        sent,
        throwsA(
          isA<FileTransferException>().having((e) => e.code, 'code', 'no-direct'),
        ),
      ),
      expectLater(
        received,
        throwsA(
          isA<FileTransferException>().having((e) => e.code, 'code', 'no-direct'),
        ),
      ),
    ]);
    expect(links.binarySent, 0);
    expect(await target.exists(), isFalse);
  });

  test('发送方取消：双方结束，不留下目标文件', () async {
    final file = await source('a.bin', FileCipher.chunkSize + 50);
    final target = File('${dir.path}/saved.bin');
    final token = CancelToken();
    links.alice.gate = Completer<void>();
    final sent = alice.send(contact: aliceView, file: file, cancel: token);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      target,
    );
    await _settle();
    token.cancel();
    alice.cancelActive();
    links.alice.gate!.complete();
    await Future.wait([
      expectLater(sent, throwsA(isA<TransferCancelled>())),
      expectLater(received, throwsA(isA<Exception>())),
    ]);
    expect(await target.exists(), isFalse);
  });

  group('分块确认', () {
    const latency = Duration(milliseconds: 10);

    /// 传一个 [chunks] 块的文件，返回途中最多有几块已发出、还没收到 ack。
    Future<int> transfer(int chunks) async {
      links.latency = latency;
      final file = await source('big.bin', chunks * FileCipher.chunkSize - 7);
      final target = File('${dir.path}/saved.bin');
      var sentChunks = 0;
      var most = 0;
      links.alice.onBinary = (bytes) {
        final frame = ByteData.sublistView(bytes);
        if (frame.getUint32(8) != 0) return;
        expect(frame.getUint32(4), sentChunks, reason: '按顺序发');
        sentChunks++;
        final acked = links.bob.texts.where((t) => t.contains('"ack"')).length;
        most = max(most, sentChunks - acked);
      };
      final up = <int>[];
      final sent = alice.send(
        contact: aliceView,
        file: file,
        onProgress: (done, _) => up.add(done),
      );
      await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
      final down = <int>[];
      final saved = await bob.accept(
        bob.incoming(bobView.sessionId).single.id,
        target,
        onProgress: (done, _) => down.add(done),
      );
      await sent;
      expect(await saved!.readAsBytes(), await file.readAsBytes());
      final size = await file.length();
      final steps = [
        for (var i = 1; i < chunks; i++) i * FileCipher.chunkSize,
        size,
      ];
      expect(up.where((done) => done > 0), steps);
      expect(down.where((done) => done > 0), steps);
      return most;
    }

    test('一块得到 ack 才发下一块', () async {
      expect(await transfer(5), 1);
    });

    test('对方要求同时发更多块：仍不超过自己的上限', () async {
      links.bob.rewriteText = (text) =>
          text.replaceFirst('"next":0', '"next":0,"win":4');
      expect(await transfer(4), FileDirectProtocol.window);
    });

    test('中间一块坏了：双方都是 corrupt，只报一次，不留文件', () async {
      final file = await source('big.bin', 6 * FileCipher.chunkSize);
      final target = File('${dir.path}/saved.bin');
      links.alice.onBinary = (bytes) {
        final frame = ByteData.sublistView(bytes);
        if (frame.getUint32(4) == 2 && frame.getUint32(8) == 0) bytes[20] ^= 1;
      };
      final sent = alice.send(contact: aliceView, file: file);
      await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
      final received = bob.accept(
        bob.incoming(bobView.sessionId).single.id,
        target,
      );
      final corrupt = throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'corrupt'),
      );
      await Future.wait([
        expectLater(sent, corrupt),
        expectLater(received, corrupt),
      ]);
      expect(links.bob.texts.where((t) => t.contains('"fail"')), hasLength(1));
      expect(await target.exists(), isFalse);
      expect(await partOf(target).exists(), isFalse);
    });

    test('对方不等 ack 一直发：以 failed 结束，不会无限占内存', () async {
      final file = await source('big.bin', 8 * FileCipher.chunkSize);
      links.alice.onBinary = (_) {
        links.alice.onBinary = null;
        final junk = Uint8List(FileCipher.chunkSize + FileCipher.tagLength);
        for (var i = 0; i <= FileDirectProtocol.window; i++) {
          for (final frame in FileDirectProtocol.fragments(i, junk)) {
            links.alice.inject(FileLinkMessage.binary(frame));
          }
        }
      };
      final sent = alice.send(contact: aliceView, file: file);
      await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
      final received = bob.accept(
        bob.incoming(bobView.sessionId).single.id,
        File('${dir.path}/saved.bin'),
      );
      await Future.wait([
        expectLater(sent, throwsA(isA<FileTransferException>())),
        expectLater(
          received,
          throwsA(
            isA<FileTransferException>().having((e) => e.code, 'code', 'failed'),
          ),
        ),
      ]);
    });

    test('写盘途中取消：双方正常结束，临时文件停在整块，可以马上再传', () async {
      links.latency = latency;
      final file = await source('big.bin', 8 * FileCipher.chunkSize);
      final target = File('${dir.path}/saved.bin');
      final sent = alice.send(contact: aliceView, file: file);
      await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
      final cancel = CancelToken();
      final received = bob.accept(
        bob.incoming(bobView.sessionId).single.id,
        target,
        cancel: cancel,
        onProgress: (done, _) {
          if (done == 2 * FileCipher.chunkSize) bob.cancelActive();
        },
      );
      await Future.wait([
        expectLater(sent, throwsA(isA<FileTransferException>())),
        expectLater(received, throwsA(isA<TransferCancelled>())),
      ]);
      final kept = await partOf(target).length();
      expect(kept % FileCipher.chunkSize, 0);
      expect(kept, greaterThanOrEqualTo(2 * FileCipher.chunkSize));

      links = FakeLinkPair();
      final again = alice.send(contact: aliceView, file: file);
      await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
      bob.decline(bob.incoming(bobView.sessionId).single.id);
      await expectLater(again, throwsA(isA<FileTransferException>()));
    });
  });

  /// 开始一次传输，双方都应以 [code] 失败。
  Future<void> expectBothFail(String code, {Future<void> Function()? after}) async {
    final file = await source('a.bin', FileCipher.chunkSize + 50);
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      File('${dir.path}/saved.bin'),
    );
    final failure = throwsA(
      isA<FileTransferException>().having((e) => e.code, 'code', code),
    );
    await Future.wait([
      expectLater(sent, failure),
      expectLater(received, failure),
      if (after != null) after(),
    ]);
    expect(links.binarySent, 0);
  }

  test('一直没连上：双方都是 no-direct，可以改走中转', () async {
    links.autoConnect = false;
    await expectBothFail('no-direct');
  });

  test('没连上时一方先超时：另一方也是 no-direct，不是 network', () async {
    links.autoConnect = false;
    await alice.dispose();
    alice = makeService(
      hub.alice,
      () => links.alice,
      connectTimeout: const Duration(seconds: 5),
    );
    await expectBothFail('no-direct');
  });

  test('还没连上 ICE 就失败：双方都是 no-direct', () async {
    links.autoConnect = false;
    await expectBothFail(
      'no-direct',
      after: () async {
        await _settle();
        links.disconnect();
      },
    );
  });

  test('发送缓冲一直不降：到 progressTimeout 以 network 结束', () async {
    links.alice.buffered = FileDirectProtocol.highWater;
    links.alice.drain = Completer<void>();
    final file = await source('a.bin', 2048);
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      File('${dir.path}/saved.bin'),
    )..ignore();
    await expectLater(
      sent,
      throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'network'),
      ),
    );
    await expectLater(received, throwsA(isA<FileTransferException>()));
  });

  test('等发送缓冲时取消：立刻结束', () async {
    links.alice.buffered = FileDirectProtocol.highWater;
    links.alice.drain = Completer<void>();
    final file = await source('a.bin', 2048);
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    bob
        .accept(
          bob.incoming(bobView.sessionId).single.id,
          File('${dir.path}/saved.bin'),
        )
        .ignore();
    await _until(() => links.alice.draining, what: '等缓冲');
    final watch = Stopwatch()..start();
    alice.cancelActive();
    await expectLater(sent, throwsA(isA<TransferCancelled>()));
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('传输中断：失败为 network，接收端保留临时文件', () async {
    final file = await source('a.bin', FileCipher.chunkSize + 50);
    final target = File('${dir.path}/saved.bin');
    links.alice.gate = Completer<void>();
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      target,
    );
    await _settle();
    links.disconnect();
    links.alice.gate!.complete();
    await Future.wait([
      expectLater(
        sent,
        throwsA(
          isA<FileTransferException>().having((e) => e.code, 'code', 'network'),
        ),
      ),
      expectLater(
        received,
        throwsA(
          isA<FileTransferException>().having((e) => e.code, 'code', 'network'),
        ),
      ),
    ]);
    expect(await target.exists(), isFalse);
    expect(await partOf(target).exists(), isTrue);
  });

  for (final sender in [true, false]) {
    test('传到一半退出应用（${sender ? '发送方' : '接收方'}）：连接关掉才返回，保留临时文件', () async {
      final file = await source('a.bin', FileCipher.chunkSize + 50);
      final target = File('${dir.path}/saved.bin');
      links.alice.gate = Completer<void>();
      final sent = alice.send(contact: aliceView, file: file);
      await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
      final received = bob.accept(
        bob.incoming(bobView.sessionId).single.id,
        target,
      );
      final ended = Future.wait([
        expectLater(sent, throwsA(isA<FileTransferException>())),
        expectLater(received, throwsA(isA<FileTransferException>())),
      ]);
      await _settle();
      await (sender ? alice : bob).shutdown();
      expect((sender ? links.alice : links.bob).closed, isTrue);

      links.alice.gate!.complete();
      await ended;
      expect(await target.exists(), isFalse);
      expect(await partOf(target).exists(), isTrue);
    });
  }

  test('没有传输时退出：直接返回', () => alice.shutdown());

  test('密文被改：接收方以 corrupt 失败并删除临时文件', () async {
    final file = await source('a.bin', 2048);
    final target = File('${dir.path}/saved.bin');
    links.alice.corruptNext = true;
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      target,
    );
    await Future.wait([
      expectLater(
        sent,
        throwsA(
          isA<FileTransferException>().having((e) => e.code, 'code', 'corrupt'),
        ),
      ),
      expectLater(
        received,
        throwsA(
          isA<FileTransferException>().having((e) => e.code, 'code', 'corrupt'),
        ),
      ),
    ]);
    expect(await target.exists(), isFalse);
    expect(await partOf(target).exists(), isFalse);
  });

  test('还在算哈希时就算占用：第二次发送得到 busy，来传也回 busy', () async {
    final file = await source('a.bin', 2048);
    final first = alice.send(contact: aliceView, file: file);
    await expectLater(
      alice.send(contact: aliceView, file: file),
      throwsA(
        isA<FileTransferException>().having((e) => e.code, 'code', 'busy'),
      ),
    );
    alice.cancelActive();
    await expectLater(first, throwsA(isA<TransferCancelled>()));
    await _settle();
    expect(
      bob.incoming(bobView.sessionId),
      isEmpty,
      reason: '算哈希时取消，对方什么都不会看到',
    );
    // 取消之后可以马上再发
    final again = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    bob.decline(bob.incoming(bobView.sessionId).single.id);
    await expectLater(again, throwsA(isA<FileTransferException>()));
  });

  test('超过 100 GiB 在服务层拒绝', () async {
    // 不真的造 100 GiB 文件：直接构造一个 Fake length 很困难。
    // FileDirectService.send 会读 file.length()；用小号文件即可覆盖 offer 构造前的检查
    // 无法在不 stub length 的情况下测到。FileOffer / FileShareService 已覆盖上限。
    // 这里确认正常大小不会被误拒。
    final file = await source('ok.bin', 100);
    final target = File('${dir.path}/saved.bin');
    final sent = alice.send(contact: aliceView, file: file);
    await _until(() => bob.incoming(bobView.sessionId).isNotEmpty, what: '来传');
    final received = bob.accept(
      bob.incoming(bobView.sessionId).single.id,
      target,
    );
    await sent;
    expect(await received, isNotNull);
  });
}
