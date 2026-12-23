import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/session/rtc_config.dart';

const _blank = {'urls': '', 'username': '', 'credential': ''};
const _stun = {'urls': defaultStunUrl, 'username': '', 'credential': ''};

/// 前几项是 [servers]，其余位置是空的，一共 8 项。
List<Map<String, dynamic>> _slots(List<Map<String, dynamic>> servers) => [
  ...servers,
  for (var i = servers.length; i < 8; i++) _blank,
];

void main() {
  group('parseTurnServers', () {
    test('只取带凭据的 TURN 服务器', () {
      final body = jsonEncode({
        'ok': true,
        'iceServers': [
          {
            'urls': ['stun:stun.cloudflare.com:3478'],
          },
          {
            'urls': ['turn:turn.cloudflare.com:3478?transport=udp', 'turns:turn.cloudflare.com:443?transport=tcp'],
            'username': 'user',
            'credential': 'pass',
          },
          {
            'urls': ['stun:other.example:3478', 'turn:other.example:3478'],
            'username': 'u2',
            'credential': 'c2',
          },
          {
            'urls': ['turn:no-credential.example:3478'],
          },
        ],
      });

      expect(parseTurnServers(body), [
        {
          'urls': ['turn:turn.cloudflare.com:3478?transport=udp', 'turns:turn.cloudflare.com:443?transport=tcp'],
          'username': 'user',
          'credential': 'pass',
        },
        {
          'urls': ['turn:other.example:3478'],
          'username': 'u2',
          'credential': 'c2',
        },
      ]);
    });

    test('格式不对或服务端报错时返回空列表', () {
      expect(parseTurnServers('not json'), isEmpty);
      expect(parseTurnServers('[]'), isEmpty);
      expect(parseTurnServers('{"ok":false,"error":"turn-not-configured"}'), isEmpty);
      expect(parseTurnServers('{"iceServers":"x"}'), isEmpty);
      expect(parseTurnServers('{"iceServers":[1,{"urls":"turn:a","username":"u","credential":"c"}]}'), isEmpty);
    });
  });

  group('buildPeerConnectionConfig', () {
    test('默认不限制候选类型；forceRelay 时只用中继', () async {
      final normal = await buildPeerConnectionConfig();
      expect(normal.containsKey('iceTransportPolicy'), isFalse);

      final forced = await buildPeerConnectionConfig(forceRelay: true);
      expect(forced['iceTransportPolicy'], 'relay');
      expect(configLeavesDtlsEnabled(forced), isTrue);
    });

    test('没有会话身份时不请求 TURN，只用 STUN', () async {
      var hits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        hits += 1;
        request.response.statusCode = 200;
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final config = await buildPeerConnectionConfig(
        signalingUrl: 'http://127.0.0.1:${server.port}',
      );
      expect(hits, 0);
      expect(config['iceServers'], _slots([_stun]));
    });

    test('带会话身份时请求带 Authorization，并把 TURN 加进 iceServers', () async {
      String? authorization;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        authorization = request.headers.value(HttpHeaders.authorizationHeader);
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'ok': true,
            'iceServers': [
              {
                // Cloudflare 文档里的顺序
                'urls': [
                  'stun:turn.example:3478',
                  'turn:turn.example:3478?transport=udp',
                  'turn:turn.example:3478?transport=tcp',
                  'turns:turn.example:5349?transport=tcp',
                  'turn:turn.example:443?transport=udp',
                  'turn:turn.example:80?transport=tcp',
                  'turns:turn.example:443?transport=tcp',
                ],
                'username': 'user',
                'credential': 'pass',
              },
            ],
          }),
        );
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final config = await buildPeerConnectionConfig(
        signalingUrl: 'http://127.0.0.1:${server.port}',
        sessionId: 'AAAAAAAAAAAAAAAAAAAAAA',
        peer: 'b',
      );
      expect(authorization, 'Whisper AAAAAAAAAAAAAAAAAAAAAA b');
      // 桌面端插件一项只认一个地址：UDP 和最后的 TLS 各占一项
      expect(
        config['iceServers'],
        _slots([
          _stun,
          {
            'urls': 'turn:turn.example:3478?transport=udp',
            'username': 'user',
            'credential': 'pass',
          },
          {
            'urls': 'turns:turn.example:443?transport=tcp',
            'username': 'user',
            'credential': 'pass',
          },
        ]),
      );
    });

    test('服务器再多也不超过插件的 8 个位置', () {
      final many = [
        for (var i = 0; i < 12; i++) {'urls': 'stun:s$i.example:3478'},
      ];
      expect(fillIceServerSlots(many), hasLength(8));
    });
  });

  group('splitTurnServer', () {
    List<Object?> pick(List<String> urls) => [
      for (final server in splitTurnServer({
        'urls': urls,
        'username': 'u',
        'credential': 'c',
      }))
        server['urls'],
    ];

    test('只有一种地址时只用一项', () {
      expect(pick(['turn:a:3478']), ['turn:a:3478']);
      expect(pick(['turn:a:1?transport=udp', 'turn:a:2?transport=udp']), [
        'turn:a:1?transport=udp',
      ]);
      expect(pick(['turn:a:80?transport=tcp', 'turns:a:443?transport=tcp']), [
        'turns:a:443?transport=tcp',
      ]);
    });
  });
}
