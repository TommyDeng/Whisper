import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whisper/contact/contact_model.dart';
import 'package:whisper/identity/identity.dart';
import 'package:whisper/pairing/pairing_flow.dart';
import 'package:whisper/pairing/pairing_manager.dart';
import 'package:whisper/pairing/pairing_payload.dart';
import 'package:whisper/relay/relay_transport.dart';
import 'package:whisper/storage/app_database.dart';
import 'package:whisper/storage/pending_invite_store.dart';

import '../relay/fake_relay.dart';

class _Identity extends Fake implements IdentityManager {
  _Identity(this._keys);
  final IdentityKeyPair _keys;

  @override
  Future<IdentityKeyPair> get identity async => _keys;
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('超时：条件未成立');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Contact _contact(String sessionId, {required int createdAt, required int lastMessageTime}) =>
    Contact(
      deviceId: sessionId,
      name: sessionId,
      x25519PublicKeyBase64: '',
      ed25519PublicKeyBase64: '',
      safetyCode: '',
      isVerified: false,
      createdAt: createdAt,
      lastMessageTime: lastMessageTime,
      sessionId: sessionId,
      peerRole: 'a',
    );

void main() {
  late FakeRelay relay;
  late PairingManager manager;
  late List<PairingNotice> notices;
  late List<Contact> saved;
  String? member;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    AppDatabase.useForTesting(
      await AppDatabase.openAt(inMemoryDatabasePath, singleInstance: false),
    );
    relay = FakeRelay();
    member = null;
    notices = [];
    saved = [];
    manager = PairingManager(
      baseUri: Uri.parse('wss://relay.test'),
      connector: relay.connect,
      identityManager: _Identity(await generateIdentityKeyPair()),
      myName: () async => '我',
      onContact: (contact) async => saved.add(contact),
      memberSession: () async => member,
    );
    manager.notices.listen(notices.add);
  });

  tearDown(() async {
    await manager.dispose();
    await AppDatabase.close();
  });

  test('发邀请时带上已有的会话', () async {
    member = 'an-existing-session-id';
    await manager.ensureInvitation();
    await _until(() => relay.attempts.isNotEmpty);
    expect(relay.attempts.single.queryParameters['member'], member);
  });

  test('中继不收：通知界面时 membersOnly 已经是 true，邀请不留在本地；重试时重新来过', () async {
    relay.rejection = const RelayRejected(403, 'members-only');
    final seen = <bool>[];
    manager.changes.listen((_) {
      if (manager.openInvitation == null) seen.add(manager.membersOnly);
    });
    await manager.ensureInvitation();
    await _until(() => notices.isNotEmpty);
    expect(notices.single.failure, PairingFailure.membersOnly);
    expect(seen, isNotEmpty);
    expect(seen, everyElement(isTrue), reason: '否则界面会不停地重新生成');
    expect(relay.attempts, hasLength(1));
    expect(await PendingInviteStore.loadActive(), isEmpty);

    relay.rejection = null;
    await manager.ensureInvitation();
    expect(manager.membersOnly, isFalse);
  });

  test('加入别人的邀请成功后，又可以发邀请了', () async {
    relay.rejection = const RelayRejected(403, 'members-only');
    await manager.ensureInvitation();
    await _until(() => notices.isNotEmpty);
    expect(manager.membersOnly, isTrue);

    relay.rejection = null;
    final alice = await generateIdentityKeyPair();
    final other = PairingManager(
      baseUri: Uri.parse('wss://relay.test'),
      connector: relay.connect,
      identityManager: _Identity(alice),
      myName: () async => '对方',
      onContact: (_) async {},
      memberSession: () async => null,
    );
    addTearDown(other.dispose);
    final invitation = await other.ensureInvitation();
    expect(await manager.join(invitation.encode()), isNull);
    await _until(() => relay.connections.length == 2);
    final joiner = relay.last..push({'type': 'welcome', 'role': 'joiner', 'state': 'open'});
    await _until(() => joiner.sentOfType('pair-request').isNotEmpty);
    final request = await PairingPayload.openRequest(
      payload: joiner.sentOfType('pair-request').single['payload'] as String,
      inviterPrivateKey: alice.x25519PrivateKey,
      token: invitation.token,
    );
    joiner.push({
      'type': 'pair-response',
      'accepted': true,
      'payload': await PairingPayload.sealResponse(
        inviterPrivateKey: alice.x25519PrivateKey,
        joinerPublicKey: request.x25519PublicKey,
        token: invitation.token,
        sessionId: PairingPayload.newSessionId(),
        inviter: PairProfile(
          x25519PublicKey: alice.x25519PublicKey,
          ed25519PublicKey: alice.ed25519PublicKey,
          name: '对方',
        ),
      ),
    });
    await _until(() => notices.length == 2);
    expect(notices.last.kind, PairingNoticeKind.contactAdded);
    expect(saved, hasLength(1));
    expect(manager.membersOnly, isFalse);
  });

  group('选哪个会话作证明', () {
    test('没有联系人：没有', () => expect(pickMemberSession(const []), isNull));

    test('有过消息的优先，其中取最近的；都没有消息就取最近添加的', () {
      final fresh = _contact('fresh', createdAt: 900, lastMessageTime: 900);
      final older = _contact('older', createdAt: 100, lastMessageTime: 100);
      final chatted = _contact('chatted', createdAt: 100, lastMessageTime: 300);
      final recent = _contact('recent', createdAt: 100, lastMessageTime: 500);
      expect(pickMemberSession([fresh, chatted, recent, older]), 'recent');
      expect(pickMemberSession([recent, fresh, chatted]), 'recent');
      expect(pickMemberSession([older, fresh]), 'fresh');
    });
  });
}
