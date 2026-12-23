import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 身份密钥对：X25519 用于密钥交换，Ed25519 用于签名。
class IdentityKeyPair {
  const IdentityKeyPair({
    required this.x25519PublicKey,
    required this.x25519PrivateKey,
    required this.ed25519PublicKey,
    required this.ed25519PrivateKey,
  });

  final Uint8List x25519PublicKey;
  final Uint8List x25519PrivateKey;
  final Uint8List ed25519PublicKey;
  final Uint8List ed25519PrivateKey;

  /// 以 Base64 编码的公钥，用于信令交换和安全码计算。
  String get x25519PublicKeyBase64 => base64Url.encode(x25519PublicKey);
  String get ed25519PublicKeyBase64 => base64Url.encode(ed25519PublicKey);

  /// 序列化为 JSON（仅公钥，私钥不序列化）。
  Map<String, String> toJson() => {
    'x25519PublicKey': x25519PublicKeyBase64,
    'ed25519PublicKey': ed25519PublicKeyBase64,
  };
}

/// 身份存储：私钥存于系统安全存储（Windows DPAPI / Linux libsecret）。
class IdentityStore {
  /// [profile] 非空时密钥名带上后缀，同一个系统账号下可以并存多个身份（本地联调用）。
  IdentityStore({FlutterSecureStorage? storage, String profile = ''})
      : _storage = storage ?? const FlutterSecureStorage(),
        _suffix = profile.isEmpty ? '' : '.$profile';

  final FlutterSecureStorage _storage;
  final String _suffix;

  String get _x25519PrivateKeyKey => 'x25519_private_key$_suffix';
  String get _ed25519PrivateKeyKey => 'ed25519_private_key$_suffix';

  /// 从安全存储加载身份密钥对，不存在、不完整或内容损坏则返回 null。
  Future<IdentityKeyPair?> load() async {
    final x25519PrivateB64 = await _storage.read(key: _x25519PrivateKeyKey);
    final ed25519PrivateB64 = await _storage.read(key: _ed25519PrivateKeyKey);
    if (x25519PrivateB64 == null || ed25519PrivateB64 == null) return null;

    final Uint8List x25519Private;
    final Uint8List ed25519Private;
    try {
      x25519Private = base64Url.decode(x25519PrivateB64);
      ed25519Private = base64Url.decode(ed25519PrivateB64);
    } on FormatException {
      return null;
    }

    return IdentityKeyPair(
      x25519PublicKey: await _deriveX25519PublicKey(x25519Private),
      x25519PrivateKey: x25519Private,
      ed25519PublicKey: await _deriveEd25519PublicKey(ed25519Private),
      ed25519PrivateKey: ed25519Private,
    );
  }

  /// 将身份密钥对保存到安全存储。
  Future<void> save(IdentityKeyPair keyPair) async {
    await _storage.write(
      key: _x25519PrivateKeyKey,
      value: base64Url.encode(keyPair.x25519PrivateKey),
    );
    await _storage.write(
      key: _ed25519PrivateKeyKey,
      value: base64Url.encode(keyPair.ed25519PrivateKey),
    );
  }

  /// 清除存储的身份密钥。
  Future<void> clear() async {
    await _storage.delete(key: _x25519PrivateKeyKey);
    await _storage.delete(key: _ed25519PrivateKeyKey);
  }

  /// 从 X25519 私钥推导公钥。
  static Future<Uint8List> _deriveX25519PublicKey(List<int> privateKey) async {
    final x25519 = X25519();
    final keyPair = await x25519.newKeyPairFromSeed(privateKey);
    final publicKey = await keyPair.extractPublicKey();
    return Uint8List.fromList(publicKey.bytes);
  }

  /// 从 Ed25519 私钥推导公钥。
  static Future<Uint8List> _deriveEd25519PublicKey(List<int> privateKey) async {
    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPairFromSeed(privateKey);
    final publicKey = await keyPair.extractPublicKey();
    return Uint8List.fromList(publicKey.bytes);
  }
}

/// 生成新的身份密钥对。
Future<IdentityKeyPair> generateIdentityKeyPair() async {
  final x25519 = X25519();
  final ed25519 = Ed25519();

  final x25519KeyPair = await x25519.newKeyPair();
  final ed25519KeyPair = await ed25519.newKeyPair();

  final x25519Private = Uint8List.fromList(await x25519KeyPair.extractPrivateKeyBytes());
  final ed25519Private = Uint8List.fromList(await ed25519KeyPair.extractPrivateKeyBytes());

  final x25519Public = await x25519KeyPair.extractPublicKey();
  final ed25519Public = await ed25519KeyPair.extractPublicKey();

  return IdentityKeyPair(
    x25519PublicKey: Uint8List.fromList(x25519Public.bytes),
    x25519PrivateKey: x25519Private,
    ed25519PublicKey: Uint8List.fromList(ed25519Public.bytes),
    ed25519PrivateKey: ed25519Private,
  );
}

/// 本机已经有联系人，身份私钥却读不到。
class IdentityUnavailableException implements Exception {
  const IdentityUnavailableException();

  @override
  String toString() => 'IdentityUnavailableException';
}

/// 身份管理器：首次启动生成身份，后续从安全存储加载。
class IdentityManager {
  IdentityManager({required this.store, required this.hasContacts});

  final IdentityStore store;

  /// 本机有没有联系人。有的话身份一定生成过，读不到私钥时不能悄悄换一个新的：
  /// 那会覆盖原来的私钥，所有联系人都得重新配对。
  final Future<bool> Function() hasContacts;

  Future<IdentityKeyPair>? _loading;

  /// 最近一次读取失败了，供界面提示。之后读到了会变回 false。
  ValueListenable<bool> get unavailable => _unavailable;
  final _unavailable = ValueNotifier(false);

  /// 获取当前身份，首次启动时生成并保存。读不到时抛异常且不缓存，下次访问重试。
  Future<IdentityKeyPair> get identity => _loading ??= _load();

  Future<IdentityKeyPair> _load() async {
    try {
      var keyPair = await store.load();
      if (keyPair == null) {
        if (await hasContacts()) throw const IdentityUnavailableException();
        keyPair = await generateIdentityKeyPair();
        await store.save(keyPair);
      }
      _unavailable.value = false;
      return keyPair;
    } catch (_) {
      _loading = null;
      _unavailable.value = true;
      rethrow;
    }
  }

  /// 清除身份（用于注销/重置）。
  Future<void> reset() async {
    _loading = null;
    await store.clear();
  }
}
