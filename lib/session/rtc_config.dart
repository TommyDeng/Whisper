/// WebRTC 连接配置：ICE 服务器（STUN，以及从中继取到的 TURN 临时凭据）。
///
/// DTLS-SRTP stays at the libwebrtc default. Do not set the legacy
/// `DtlsSrtpKeyAgreement: false` constraint, and do not strip `a=fingerprint`.
import 'dart:convert';
import 'dart:io';

const String defaultStunUrl = 'stun:stun.cloudflare.com:3478';

/// 解析中继 `GET /turn-credentials` 的响应，只取带凭据的 TURN 服务器。
/// 格式不对时返回空列表（调用方退回只用 STUN）。
List<Map<String, dynamic>> parseTurnServers(String body) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } catch (_) {
    return const [];
  }
  if (json is! Map<String, dynamic> || json['ok'] == false) return const [];
  final list = json['iceServers'];
  if (list is! List) return const [];

  final servers = <Map<String, dynamic>>[];
  for (final item in list) {
    if (item is! Map) continue;
    final urls = item['urls'];
    final username = item['username'];
    final credential = item['credential'];
    if (urls is! List || username is! String || credential is! String) continue;
    final turnUrls = [
      for (final url in urls)
        if (url is String && (url.startsWith('turn:') || url.startsWith('turns:'))) url,
    ];
    if (turnUrls.isEmpty) continue;
    servers.add({'urls': turnUrls, 'username': username, 'credential': credential});
  }
  return servers;
}

/// 桌面端插件底层固定留了这么多个 ICE 服务器的位置，多写会越界。
const int _iceServerSlots = 8;

/// 把 [servers] 补满全部位置，用不到的填空地址（底层会跳过）。
///
/// 桌面端插件（flutter_webrtc 1.6.3）所有连接共用一份配置，新配置只覆盖写到的项：
/// 不补满的话，上次通话留下的 TURN 会混进之后的连接。
List<Map<String, dynamic>> fillIceServerSlots(
  List<Map<String, dynamic>> servers,
) => [
  for (var i = 0; i < _iceServerSlots; i++)
    {
      'urls': '',
      'username': '',
      'credential': '',
      if (i < servers.length) ...servers[i],
    },
];

/// 从一个 TURN 服务器的多个地址里挑要用的，每个地址单独成一项。
///
/// 桌面端插件对一个服务器只用它的最后一个地址，Cloudflare 返回的最后一个走 TLS，
/// 丢包时语音会卡。所以加上一个 UDP 地址（ICE 会优先选它），再留最后一个
/// 非 UDP 地址给禁了 UDP 的网络。不全用，免得每个地址都去占一份中继。
List<Map<String, dynamic>> splitTurnServer(Map<String, dynamic> server) {
  final urls = (server['urls'] as List).cast<String>();
  bool isUdp(String url) =>
      url.startsWith('turn:') && !url.contains('transport=tcp');
  final udp = urls.where(isUdp).take(1);
  final other = urls.reversed.where((url) => !isUdp(url)).take(1);
  return [
    for (final url in [...udp, ...other]) {...server, 'urls': url},
  ];
}

/// [forceRelay] 为 true 时只用 TURN 中继候选（验收“强制中继”路径用）；
/// 这时如果拿不到 TURN 凭据，通话会连不上。
///
/// 取 TURN 凭据必须带上当前会话身份（[sessionId] 和 [peer]，与文件接口相同的
/// `Authorization: Whisper <sessionId> <peer>`）。缺身份或中继拒绝时只用 STUN。
Future<Map<String, dynamic>> buildPeerConnectionConfig({
  String? signalingUrl,
  bool forceRelay = false,
  String? sessionId,
  String? peer,
}) async {
  final iceServers = <Map<String, dynamic>>[
    {'urls': defaultStunUrl},
  ];

  final hasAuth = sessionId != null &&
      sessionId.isNotEmpty &&
      (peer == 'a' || peer == 'b');

  // 从中继获取 TURN 临时凭据。没有会话身份就不请求，避免无鉴权领取。
  if (hasAuth && signalingUrl != null && signalingUrl.isNotEmpty) {
    final client = HttpClient();
    try {
      final base = signalingUrl
          .replaceFirst('wss://', 'https://')
          .replaceFirst('ws://', 'http://');
      final uri = Uri.parse(base).resolve('/turn-credentials');
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 5));
      request.headers.set(HttpHeaders.authorizationHeader, 'Whisper $sessionId $peer');
      final response = await request.close().timeout(const Duration(seconds: 5));
      final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        iceServers.addAll(parseTurnServers(body).expand(splitTurnServer));
      }
    } catch (_) {
      // TURN 获取失败不阻断，回退到 STUN/直连
    } finally {
      client.close(force: true);
    }
  }

  return {
    'iceServers': fillIceServerSlots(iceServers),
    'sdpSemantics': 'unified-plan',
    'bundlePolicy': 'max-bundle',
    'rtcpMuxPolicy': 'require',
    'iceCandidatePoolSize': 0,
    if (forceRelay) 'iceTransportPolicy': 'relay',
  };
}

bool configLeavesDtlsEnabled(Map<String, dynamic> config) {
  final legacy = config['DtlsSrtpKeyAgreement'];
  if (legacy == false || legacy == 'false') return false;
  return true;
}

class DtlsFingerprint {
  const DtlsFingerprint(this.algorithm, this.value);

  final String algorithm;
  final String value;

  @override
  String toString() => '$algorithm $value';
}

DtlsFingerprint? parseFingerprint(String? sdp) {
  if (sdp == null || sdp.isEmpty) return null;
  final match = RegExp(r'a=fingerprint:(\S+)\s+(\S+)', caseSensitive: false).firstMatch(sdp);
  if (match == null) return null;
  return DtlsFingerprint(match.group(1)!, match.group(2)!);
}
