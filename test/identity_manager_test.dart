// 身份私钥读不到时，不能悄悄换一个新身份。
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/identity/identity_store.dart';

class _FlakyStore extends IdentityStore {
  bool locked = false;

  @override
  Future<IdentityKeyPair?> load() async {
    if (locked) throw Exception('keyring locked');
    return super.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var contacts = false;
  late _FlakyStore store;
  late IdentityManager manager;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    contacts = false;
    store = _FlakyStore();
    manager = IdentityManager(store: store, hasContacts: () async => contacts);
  });

  test('第一次启动生成身份；同时多次访问得到同一个', () async {
    final both = await Future.wait([manager.identity, manager.identity]);
    expect(identical(both[0], both[1]), isTrue);
    expect(manager.unavailable.value, isFalse);

    final restarted = IdentityManager(
      store: _FlakyStore(),
      hasContacts: () async => true,
    );
    expect(
      (await restarted.identity).x25519PublicKeyBase64,
      both[0].x25519PublicKeyBase64,
    );
  });

  test('有联系人却没有私钥：报错，不生成也不写入；私钥回来后恢复', () async {
    final original = await generateIdentityKeyPair();
    contacts = true;
    await expectLater(
      manager.identity,
      throwsA(isA<IdentityUnavailableException>()),
    );
    expect(manager.unavailable.value, isTrue);
    expect(await store.load(), isNull);

    await store.save(original);
    expect(
      (await manager.identity).x25519PublicKeyBase64,
      original.x25519PublicKeyBase64,
    );
    expect(manager.unavailable.value, isFalse);
  });

  test('私钥只剩一半或内容损坏：有联系人时报错，没有时重新生成', () async {
    for (final values in [
      {'x25519_private_key': 'AAAA'},
      {'x25519_private_key': '不是 base64', 'ed25519_private_key': '!'},
    ]) {
      FlutterSecureStorage.setMockInitialValues(Map.of(values));
      contacts = true;
      await expectLater(
        manager.identity,
        throwsA(isA<IdentityUnavailableException>()),
      );
      contacts = false;
      expect(await manager.identity, isNotNull);
      await manager.reset();
    }
  });

  test('密钥环还没解锁：抛出原因，解锁后可以重试', () async {
    final original = await generateIdentityKeyPair();
    await store.save(original);
    store.locked = true;
    await expectLater(manager.identity, throwsException);
    expect(manager.unavailable.value, isTrue);
    store.locked = false;
    expect(
      (await manager.identity).x25519PublicKeyBase64,
      original.x25519PublicKeyBase64,
    );
  });
}
