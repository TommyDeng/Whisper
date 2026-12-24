/// 聊天消息的端到端加密。格式见 docs/message-format.md。
///
/// 中继只看到这里产出的密文字符串；会话 ID、发送方身份和消息 ID 都绑定在
/// 附加数据里，中继把密文挪到别的会话、反射回发送方或换一个消息 ID 重放都会解密失败。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// 一条消息的明文内容。
class ChatContent {
  const ChatContent({
    required this.type,
    required this.body,
    required this.sentAt,
    this.burn = false,
    this.receiptKind,
    this.ids = const [],
  });

  /// 文本消息。[burn] 为 true 表示阅后即焚。
  const ChatContent.text(this.body, {required this.sentAt, this.burn = false})
    : type = typeText,
      receiptKind = null,
      ids = const [];

  /// 回执：[kind] 是 [receiptDelivered] 或 [receiptRead]，[ids] 是被确认的消息 ID。
  const ChatContent.receipt(String kind, this.ids, {required this.sentAt})
    : type = typeReceipt,
      body = '',
      burn = false,
      receiptKind = kind;

  /// 文件消息：[body] 是 `FileOffer.encode()` 的结果。文件内容另经文件中转接口传输。
  const ChatContent.file(this.body, {required this.sentAt})
    : type = typeFile,
      burn = false,
      receiptKind = null,
      ids = const [];

  /// 通话信令：[body] 是 `CallSignal.encode()` 的结果。只作为临时消息发送，不落库。
  const ChatContent.call(this.body, {required this.sentAt})
    : type = typeCall,
      burn = false,
      receiptKind = null,
      ids = const [];

  /// 大文件直传信令：[body] 是 `FileDirectSignal.encode()` 的结果。只作为临时消息发送，不落库。
  const ChatContent.fileSignal(this.body, {required this.sentAt})
    : type = typeFileSignal,
      burn = false,
      receiptKind = null,
      ids = const [];

  /// 通话记录：[body] 描述一通通话的结果。只在本地落库，不经网络发送。
  const ChatContent.callLog(this.body, {required this.sentAt})
    : type = typeCallLog,
      burn = false,
      receiptKind = null,
      ids = const [];

  static const String typeText = 'text';
  static const String typeFile = 'file';
  static const String typeReceipt = 'receipt';
  static const String typeCall = 'call';
  static const String typeFileSignal = 'fsig';

  /// 通话记录：[body] 是一通通话的结果（见 CallRecord）。只在本地落库、从不经网络发送：
  /// 每端按自己的视角各记一条。
  static const String typeCallLog = 'calllog';

  static const String receiptDelivered = 'delivered';
  static const String receiptRead = 'read';

  /// 一条回执最多带多少个消息 ID。
  static const int maxReceiptIds = 100;

  /// 内容类型：[typeText]、[typeFile]、[typeReceipt]、[typeCall]、[typeFileSignal] 或
  /// [typeCallLog]；不认识的类型由接收方忽略。
  final String type;
  final String body;

  /// 发送方本地时间，unix 毫秒。
  final int sentAt;

  /// 仅文本：阅后即焚。
  final bool burn;

  /// 仅回执：种类。
  final String? receiptKind;

  /// 仅回执：被确认的消息 ID。
  final List<String> ids;
}

/// 密文无法解开或内容不合法。不携带任何密钥或明文。
class MessageCodecException implements Exception {
  const MessageCodecException(this.reason);

  final String reason;

  @override
  String toString() => 'MessageCodecException($reason)';
}

class MessageCodec {
  MessageCodec._();

  /// 文本消息正文的上限（UTF-8 字节）。
  static const int maxTextBytes = 16 * 1024;

  /// 文件消息正文的上限（UTF-8 字节）。
  static const int maxFileBodyBytes = 2048;

  /// 通话信令正文的上限（UTF-8 字节）。
  static const int maxSignalBytes = 32 * 1024;

  /// 明文填充到这个大小的整数倍，减少长度泄露。
  static const int paddingBlock = 1024;

  static final _aead = Xchacha20.poly1305Aead();
  static final _random = Random.secure();

  /// 新的消息 ID：16 字节随机数的 base64url（22 个字符）。
  static String newMessageId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return _encode(bytes);
  }

  /// 会话密钥：双方身份密钥做 X25519，再用 HKDF 绑定到会话 ID。
  static Future<SecretKey> deriveKey({
    required Uint8List myPrivateKey,
    required Uint8List peerPublicKey,
    required String sessionId,
  }) async {
    if (myPrivateKey.length != 32 || peerPublicKey.length != 32) {
      throw ArgumentError('密钥必须为 32 字节');
    }
    final x25519 = X25519();
    final shared = await x25519.sharedSecretKey(
      keyPair: await x25519.newKeyPairFromSeed(myPrivateKey),
      remotePublicKey: SimplePublicKey(peerPublicKey, type: KeyPairType.x25519),
    );
    final sharedBytes = await shared.extractBytes();
    if (sharedBytes.every((b) => b == 0)) {
      // 对方公钥是低阶点：共享密钥对任何人都一样，不能用
      throw const MessageCodecException('weak-key');
    }
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: SecretKey(sharedBytes),
      nonce: utf8.encode(sessionId),
      info: utf8.encode('whisper/session-key/v1'),
    );
  }

  /// 内容过长或不合法时抛 [ArgumentError]。
  static void validate(ChatContent content) {
    if (content.type == ChatContent.typeText &&
        utf8.encode(content.body).length > maxTextBytes) {
      throw ArgumentError('消息过长');
    }
    if (content.type == ChatContent.typeFile &&
        utf8.encode(content.body).length > maxFileBodyBytes) {
      throw ArgumentError('文件描述过长');
    }
    if ((content.type == ChatContent.typeCall ||
            content.type == ChatContent.typeFileSignal) &&
        utf8.encode(content.body).length > maxSignalBytes) {
      throw ArgumentError('信令过长');
    }
    if (content.type == ChatContent.typeReceipt) {
      final kind = content.receiptKind;
      if (kind != ChatContent.receiptDelivered &&
          kind != ChatContent.receiptRead) {
        throw ArgumentError('不合法的回执种类');
      }
      final ids = content.ids;
      if (ids.isEmpty) throw ArgumentError('回执必须至少包含一个消息 ID');
      if (ids.length > ChatContent.maxReceiptIds) {
        throw ArgumentError('回执包含的消息 ID 超过上限');
      }
      for (final id in ids) {
        if (id.length > 64) throw ArgumentError('消息 ID 超过 64 个字符');
      }
    }
  }

  /// 加密一条消息，返回交给中继的 payload。
  static Future<String> seal({
    required SecretKey key,
    required String sessionId,
    required String senderRole,
    required String messageId,
    required ChatContent content,
  }) async {
    validate(content);
    final jsonMap = <String, Object?>{
      't': content.type,
      'body': content.body,
      'ts': content.sentAt,
    };
    if (content.type == ChatContent.typeReceipt) {
      jsonMap['kind'] = content.receiptKind;
      jsonMap['ids'] = content.ids;
    } else if (content.burn && content.type != ChatContent.typeFile) {
      jsonMap['burn'] = true;
    }
    final bytes = utf8.encode(jsonEncode(jsonMap));
    final padded = Uint8List(
      ((4 + bytes.length + paddingBlock - 1) ~/ paddingBlock) * paddingBlock,
    );
    ByteData.sublistView(padded).setUint32(0, bytes.length);
    padded.setRange(4, 4 + bytes.length, bytes);

    final box = await _aead.encrypt(
      padded,
      secretKey: key,
      nonce: _aead.newNonce(),
      aad: _aad(sessionId, senderRole, messageId),
    );
    return jsonEncode({
      'v': 1,
      'nonce': _encode(box.nonce),
      'ct': _encode(box.cipherText),
      'mac': _encode(box.mac.bytes),
    });
  }

  /// 解开一条消息。任何不对劲都抛 [MessageCodecException]。
  static Future<ChatContent> open({
    required SecretKey key,
    required String sessionId,
    required String senderRole,
    required String messageId,
    required String payload,
  }) async {
    final List<int> nonce, cipherText, mac;
    try {
      final envelope = jsonDecode(payload);
      if (envelope is! Map<String, dynamic> || envelope['v'] != 1) {
        throw const FormatException();
      }
      nonce = _decode(envelope['nonce']);
      cipherText = _decode(envelope['ct']);
      mac = _decode(envelope['mac']);
      if (nonce.length != 24 || mac.length != 16) throw const FormatException();
    } catch (_) {
      throw const MessageCodecException('malformed');
    }

    final List<int> padded;
    try {
      padded = await _aead.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: _aad(sessionId, senderRole, messageId),
      );
    } catch (_) {
      throw const MessageCodecException('decrypt-failed');
    }

    try {
      final bytes = Uint8List.fromList(padded);
      final length = ByteData.sublistView(bytes).getUint32(0);
      if (length > bytes.length - 4) throw const FormatException();
      final json = jsonDecode(utf8.decode(bytes.sublist(4, 4 + length)));
      if (json is! Map<String, dynamic>) throw const FormatException();
      final type = json['t'];
      final body = json['body'];
      final sentAt = json['ts'];
      if (type is! String || body is! String || sentAt is! int) {
        throw const FormatException();
      }

      final burn = json['burn'];
      if (burn != null && burn is! bool) {
        throw const MessageCodecException('bad-content');
      }

      if (type == ChatContent.typeReceipt) {
        final kind = json['kind'];
        final ids = json['ids'];
        if (kind is! String) throw const MessageCodecException('bad-content');
        if (ids is! List ||
            ids.isEmpty ||
            ids.length > ChatContent.maxReceiptIds) {
          throw const MessageCodecException('bad-content');
        }
        for (final id in ids) {
          if (id is! String || id.length > 64) {
            throw const MessageCodecException('bad-content');
          }
        }
        return ChatContent(
          type: type,
          body: body,
          sentAt: sentAt,
          receiptKind: kind,
          ids: List<String>.from(ids),
        );
      }

      return ChatContent(
        type: type,
        body: body,
        sentAt: sentAt,
        burn: burn == true,
      );
    } catch (e) {
      if (e is MessageCodecException) rethrow;
      throw const MessageCodecException('bad-content');
    }
  }

  static List<int> _aad(
    String sessionId,
    String senderRole,
    String messageId,
  ) => utf8.encode('whisper/msg/v1\n$sessionId\n$senderRole\n$messageId');

  static String _encode(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static List<int> _decode(Object? value) {
    if (value is! String) throw const FormatException();
    return base64Url.decode(base64Url.normalize(value));
  }
}
