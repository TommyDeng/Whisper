
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/files/file_direct_link.dart';

/// 冒充桌面端插件：能查缓冲量，但从不发“缓冲已降低”事件。
class _FakePlugin {
  _FakePlugin() {
    messenger.setMockMethodCallHandler(_method, _handle);
    messenger.setMockStreamHandler(_event, _silent);
    messenger.setMockStreamHandler(_peerEvent, _silent);
    messenger.setMockStreamHandler(_channelEvent, _silent);
  }

  static const _method = MethodChannel('FlutterWebRTC.Method');
  static const _event = EventChannel('FlutterWebRTC.Event');
  static const _peerEvent = EventChannel('FlutterWebRTC/peerConnectionEventpc');
  static const _channelEvent = EventChannel(
    'FlutterWebRTC/dataChannelEventpcdc',
  );
  static final _silent = MockStreamHandler.inline(onListen: (_, _) {});

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<Object?, Object?>? configuration;
  int buffered = 0;

  /// 每查一次缓冲量就减少这么多。
  int drainPerRead = 0;
  int reads = 0;

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'createPeerConnection':
        configuration = (call.arguments as Map)['configuration'] as Map;
        return {'peerConnectionId': 'pc'};
      case 'createDataChannel':
        return {'id': 0, 'label': 'whisper-file', 'flutterId': 'dc'};
      case 'createOffer':
        return {'sdp': 'offer-sdp', 'type': 'offer'};
      case 'dataChannelGetBufferedAmount':
        reads++;
        final now = buffered;
        buffered = (buffered - drainPerRead).clamp(0, buffered);
        return {'bufferedAmount': now};
      default:
        return null;
    }
  }

  void dispose() {
    messenger.setMockMethodCallHandler(_method, null);
    messenger.setMockStreamHandler(_event, null);
    messenger.setMockStreamHandler(_peerEvent, null);
    messenger.setMockStreamHandler(_channelEvent, null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakePlugin plugin;
  late WebRtcFileLink link;

  setUp(() async {
    plugin = _FakePlugin();
    link = WebRtcFileLink();
    link.candidates.listen((_) {});
    link.states.listen((_) {});
    link.messages.listen((_) {});
    await link.createOffer();
  });

  tearDown(() async {
    await link.close();
    plugin.dispose();
  });

  test('配置写满全部服务器位置，不会混进上次通话的 TURN', () {
    final servers = plugin.configuration!['iceServers'] as List;
    // 插件底层固定 8 个位置：少写会留下旧的，多写会越界
    expect(servers, hasLength(8));
    for (final server in servers.cast<Map>()) {
      expect(server['urls'], anyOf(isEmpty, startsWith('stun:')));
      expect(server['username'], '');
      expect(server['credential'], '');
    }
    expect((servers.first as Map)['urls'], startsWith('stun:'));
    expect(plugin.configuration!['iceTransportPolicy'], 'all');
  });

  test('插件不发“缓冲已降低”事件，也能等到缓冲降下来', () async {
    plugin.buffered = 1024 * 1024;
    plugin.drainPerRead = 200 * 1024;
    await link.sendBinary(Uint8List(16));
    await link.waitForDrain().timeout(const Duration(seconds: 2));
    expect(
      plugin.buffered,
      lessThanOrEqualTo(FileDirectProtocolLowWater.lowWater),
    );
    expect(plugin.reads, greaterThan(1));
  });

  test('缓冲不降时，关闭连接会结束等待', () async {
    plugin.buffered = 1024 * 1024;
    var done = false;
    final waiting = link.waitForDrain().then((_) => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(done, isFalse);
    await link.close();
    await waiting.timeout(const Duration(seconds: 1));
  });
}
