import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whisper/pairing/invitation_code.dart';
import 'package:whisper/pairing/pairing_flow.dart';
import 'package:whisper/pairing/pairing_manager.dart';
import 'package:whisper/pairing/pairing_page.dart';
import 'package:whisper/storage/storage.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';

/// 邀请码要等 [ready] 完成才生成，用来看生成前后对话框大小。
class _SlowManager extends _FakeManager {
  final ready = Completer<void>();
  bool _made = false;

  @override
  InvitationCode? get openInvitation => _made ? _invitation : null;

  @override
  Future<InvitationCode> ensureInvitation() async {
    await ready.future;
    _made = true;
    return _invitation;
  }
}

class _FakeManager extends Fake implements PairingManager {
  final _invitation = InvitationCode(
    publicKey: Uint8List.fromList(List.generate(32, (i) => i)),
    token: Uint8List.fromList(List.generate(16, (i) => i + 100)),
    expiry: 1900000000,
  );

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Stream<PairingNotice> get notices => const Stream.empty();

  @override
  List<IncomingPairRequest> get incomingRequests => const [];

  @override
  List<OutgoingJoin> get joins => const [];

  @override
  InvitationCode? get openInvitation => _invitation;

  @override
  Future<InvitationCode> ensureInvitation() async => _invitation;

  @override
  bool isRegistered(InvitationCode invitation) => true;
}

/// 中继不收我们的邀请，直到 [accept]。
class _RefusedManager extends _FakeManager {
  final _changed = StreamController<void>.broadcast();
  bool _membersOnly = false;
  bool _open = false;
  int created = 0;

  @override
  Stream<void> get changes => _changed.stream;

  @override
  bool get membersOnly => _membersOnly;

  @override
  InvitationCode? get openInvitation => _open ? _invitation : null;

  @override
  Future<InvitationCode> ensureInvitation() async {
    created++;
    _open = true;
    return _invitation;
  }

  void refuse() {
    _open = false;
    _membersOnly = true;
    _changed.add(null);
  }

  void accept() {
    _membersOnly = false;
    _changed.add(null);
  }
}

void main() {
  testWidgets('添加联系人是一个对话框，点关闭收起', (tester) async {
    final manager = _FakeManager();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPairingDialog(context, manager: manager),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('添加联系人'), findsOneWidget);
    expect(find.text('输入对方的邀请码'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    // 背后的页面还在，说明没有整页跳转
    expect(find.text('打开'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('窗口很矮时内容可以滚动，不溢出', (tester) async {
    tester.view.physicalSize = const Size(500, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PairingPage(manager: _FakeManager())),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('邀请码生成前后对话框一样大，不跳动', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final manager = _SlowManager();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: PairingPage(manager: manager)),
      ),
    );
    await tester.pump();
    expect(find.byType(QrImageView), findsNothing);
    final before = tester.getRect(find.byType(Dialog));

    manager.ready.complete();
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(tester.getRect(find.byType(Dialog)), before);
  });

  testWidgets('中继不收我们的邀请：说明原因，不反复重新生成；加上联系人后再生成', (tester) async {
    final manager = _RefusedManager();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: PairingPage(manager: manager)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);

    manager.refuse();
    await tester.pumpAndSettle();
    manager.refuse();
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('还不能发邀请'), findsOneWidget);
    expect(find.textContaining('请让对方把邀请码发给你'), findsOneWidget);
    expect(find.text('输入对方的邀请码'), findsOneWidget);
    expect(manager.created, 1);

    manager.accept();
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(manager.created, 2);
  });

  testWidgets('已有邀请码时第一帧就显示二维码', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PairingPage(manager: _FakeManager())),
      ),
    );
    expect(find.byType(QrImageView), findsOneWidget);
  });

  group('进行中', () {
    late _BusyManager manager;

    // 配对之前要先存自己的名字
    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      AppDatabase.useForTesting(
        await AppDatabase.openAt(inMemoryDatabasePath, singleInstance: false),
      );
    });
    tearDown(AppDatabase.close);

    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      manager = _BusyManager();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(body: PairingPage(manager: manager)),
        ),
      );
      await tester.pump();
    }

    Future<void> tapThrice(WidgetTester tester, Finder button) async {
      for (var i = 0; i < 3; i++) {
        await tester.tap(button, warnIfMissed: false);
        await tester.pump();
      }
      await tester.pump(kBusyDelay);
    }

    Finder spinner(Finder button) =>
        find.descendant(of: button, matching: find.byType(BusySpinner));

    testWidgets('批准连点三次只执行一次，期间拒绝也无效', (tester) async {
      await pump(tester);
      final approve = find.widgetWithText(FilledButton, '批准');
      final reject = find.widgetWithText(TextButton, '拒绝');
      await tapThrice(tester, approve);
      expect(spinner(approve), findsOneWidget);
      await tapThrice(tester, reject);
      expect(spinner(reject), findsNothing);
      expect(manager.log, ['approve r1']);

      manager.gate.complete();
      await tester.pump();
      await tester.pump();
      expect(spinner(approve), findsNothing);
    });

    testWidgets('批准没成功：提示，可以再点', (tester) async {
      await pump(tester);
      manager.fail = true;
      final approve = find.widgetWithText(FilledButton, '批准');
      await tapThrice(tester, approve);
      manager.gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('没有成功，请再试一次。'), findsOneWidget);
      await tester.tap(approve);
      await tester.pump();
      expect(manager.log, ['approve r1', 'approve r1']);
    });

    testWidgets('拒绝、取消、配对连点三次都只执行一次', (tester) async {
      await pump(tester);
      final reject = find.widgetWithText(TextButton, '拒绝');
      final cancel = find.widgetWithText(TextButton, '取消');
      final join = find.widgetWithText(FilledButton, '配对');
      await tester.enterText(find.byType(TextField).last, 'CODE');
      await tester.tap(join);
      await tester.tap(join);
      await tester.tap(join);
      await tester.tap(reject);
      await tester.tap(reject);
      await tester.tap(reject);
      await tapThrice(tester, cancel);
      expect(spinner(cancel), findsOneWidget);
      expect(spinner(join), findsOneWidget);
      // 回车和按钮是同一个操作
      await tester.testTextInput.receiveAction(TextInputAction.done);
      for (var i = 0; i < 100 && manager.log.length < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(
        manager.log,
        unorderedEquals(['reject r1', 'cancel j1', 'join CODE']),
      );
      manager.gate.complete();
      await tester.pump();
      await tester.pump();
      expect(spinner(join), findsNothing);
      expect(find.text('CODE'), findsNothing);
    });

    testWidgets('粘贴邀请码：连点三次只读一次剪贴板，读完填进输入框', (tester) async {
      final gate = Completer<void>();
      var reads = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method != 'Clipboard.getData') return null;
          reads++;
          await gate.future;
          return {'text': ' ABCD \n'};
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pump(tester);
      final paste = find.byTooltip('粘贴邀请码');
      await tester.tap(paste);
      await tester.pump();
      expect(
        spinner(find.widgetWithIcon(BusyIconButton, Icons.content_paste)),
        findsOneWidget,
      );
      await tester.tap(paste, warnIfMissed: false);
      await tester.tap(paste, warnIfMissed: false);
      gate.complete();
      await tester.pump();
      await tester.pump(kBusyMinVisible);
      expect(reads, 1);
      expect(find.text('ABCD'), findsOneWidget);
    });
  });
}

/// 有一个等批准的请求和一个等对方批准的加入；每个操作都等 [gate]。
class _BusyManager extends _FakeManager {
  final gate = Completer<void>();
  final log = <String>[];
  bool fail = false;

  @override
  List<IncomingPairRequest> get incomingRequests => const [
    IncomingPairRequest(inviteId: 'r1', name: '阿哲', safetyCode: '12345'),
  ];

  @override
  List<OutgoingJoin> get joins => const [
    OutgoingJoin(inviteId: 'j1', status: PairingStatus.waiting),
  ];

  @override
  bool get membersOnly => false;

  Future<void> _do(String what) async {
    log.add(what);
    await gate.future;
    if (fail) throw StateError('没成功');
  }

  @override
  Future<void> approve(String inviteId) => _do('approve $inviteId');

  @override
  void reject(String inviteId) => log.add('reject $inviteId');

  @override
  Future<void> cancelJoin(String inviteId) => _do('cancel $inviteId');

  @override
  Future<JoinError?> join(String code) async {
    await _do('join $code');
    return null;
  }
}
