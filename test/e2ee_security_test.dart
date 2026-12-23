// 耳语 E2EE 安全测试。
//
// 测试覆盖：
// - 身份密钥生成
// - 安全码计算与验证

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';

import 'package:whisper/identity/identity.dart';

void main() {
  group('身份密钥测试', () {
    test('X25519 密钥对生成', () async {
      final x25519 = X25519();
      final keyPair = await x25519.newKeyPair();
      final publicKey = await keyPair.extractPublicKey();
      expect(publicKey, isNotNull);
      expect(publicKey.bytes.length, 32);
    });

    test('IdentityKeyPair 构造', () {
      final keyPair = IdentityKeyPair(
        x25519PublicKey: Uint8List(32),
        x25519PrivateKey: Uint8List(32),
        ed25519PublicKey: Uint8List(32),
        ed25519PrivateKey: Uint8List(32),
      );
      expect(keyPair.ed25519PublicKey.length, 32);
      expect(keyPair.x25519PublicKeyBase64.isNotEmpty, isTrue);
    });
  });

  group('安全码测试', () {
    test('安全码计算确定性', () {
      final code1 = SafetyCode.compute('AAAA', 'BBBB');
      final code2 = SafetyCode.compute('BBBB', 'AAAA');

      // 顺序不应影响结果
      expect(code1, code2);
      expect(code1.split(' ').length, 12);
      expect(code1.split(' ').every((s) => s.length == 5), isTrue);
    });

    test('安全码验证格式', () {
      final code = SafetyCode.compute('AAAA', 'BBBB');
      expect(SafetyCode.isValid(code), isTrue);
      expect(SafetyCode.isValid('invalid'), isFalse);
    });
  });
}
