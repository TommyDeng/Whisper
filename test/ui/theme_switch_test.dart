// 系统切换深浅时：不残留旧颜色，不丢正在做的事。
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:whisper/call/call_audio.dart';
import 'package:whisper/call/call_service.dart';
import 'package:whisper/contact/contact_model.dart';
import 'package:whisper/desktop/appearance.dart';
import 'package:whisper/desktop/autostart.dart';
import 'package:whisper/files/file_cipher.dart';
import 'package:whisper/files/file_offer.dart';
import 'package:whisper/files/file_send_queue.dart';
import 'package:whisper/files/file_share_service.dart';
import 'package:whisper/messaging/call_record.dart';
import 'package:whisper/messaging/messaging_service.dart';
import 'package:whisper/pairing/invitation_code.dart';
import 'package:whisper/pairing/pairing_flow.dart';
import 'package:whisper/pairing/pairing_manager.dart';
import 'package:whisper/pairing/pairing_page.dart';
import 'package:whisper/relay/session_client.dart';
import 'package:whisper/ui/about.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';
import 'package:whisper/ui/call_overlay.dart';
import 'package:whisper/ui/chat_draft.dart';
import 'package:whisper/ui/chat_screen.dart';
import 'package:whisper/ui/chat_text.dart';
import 'package:whisper/ui/confirm_dialog.dart';
import 'package:whisper/ui/contacts_list.dart';
import 'package:whisper/ui/file_transfer_ui.dart';
import 'package:whisper/ui/image_viewer.dart';
import 'package:whisper/ui/main_app.dart';
import 'package:whisper/ui/safety_code_dialog.dart';
import 'package:whisper/update/app_update.dart';
import 'package:whisper/voice/ice_strategy.dart';

const _safetyCode =
    '48213 90517 33862 70194 25608 91347 '
    '06482 71935 58026 13479 82650 40371';

Contact _contact(String id, String name, {bool verified = true}) => Contact(
  deviceId: id,
  name: name,
  x25519PublicKeyBase64: 'q83vEjRWeJA=',
  ed25519PublicKeyBase64: 'sig-$id',
  safetyCode: _safetyCode,
  isVerified: verified,
  createdAt: 1,
  lastMessageTime: 1,
  sessionId: 'session-$id',
  peerRole: 'b',
);

final _people = [
  _contact('a', '林小满'),
  _contact('b', '周大海', verified: false),
  _contact('c', 'Mia'),
];

class _Transfer extends Fake implements FileTransferState {
  _Transfer(
    this.name, {
    this.isUpload = true,
    this.needsAccept = false,
    this.error,
  });

  @override
  final String name;
  @override
  String get id => name;
  @override
  int get total => 1000;
  @override
  final bool isUpload;
  @override
  final bool needsAccept;
  @override
  bool get isDirect => true;
  @override
  final String? error;
  @override
  bool get failed => error != null;
  @override
  final ValueListenable<int> progress = ValueNotifier(400);
}

class _Queued extends Fake implements QueuedFile {
  @override
  String get id => 'q';
  @override
  String get name => '清单.txt';
  @override
  String? get confirmReason => null;
  @override
  bool get waitingForPeer => true;
}

class _Queue extends Fake implements FileSendQueue {
  _Queue(this.items);

  final List<QueuedFile> items;

  @override
  List<QueuedFile> waiting(String sessionId) => items;
  @override
  List<QueuedFile> ask(String sessionId) => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Files extends Fake implements FileShareService {
  _Files({
    this.up = const [],
    this.inc = const [],
    this.down = const {},
    this.paths = const {},
    List<QueuedFile> waiting = const [],
  }) : queue = _Queue(waiting);

  final List<FileTransferState> up;
  final List<FileTransferState> inc;
  final Map<String, FileTransferState> down;
  final Map<String, String> paths;

  @override
  final FileSendQueue queue;
  @override
  Stream<String> get updates => const Stream.empty();
  @override
  List<FileTransferState> uploads(String sessionId) => up;
  @override
  List<FileTransferState> incoming(String sessionId) => inc;
  @override
  FileTransferState? downloadState(String id) => down[id];
  @override
  Future<Map<String, String>> localPaths(String sessionId) async => paths;
}

class _Messaging extends Fake implements MessagingService {
  _Messaging(this.list);

  final List<ChatMessage> list;

  @override
  Stream<String> get updates => const Stream.empty();
  @override
  List<ChatMessage> unsavedMessages(String sessionId) => [];
  @override
  bool peerOnline(String sessionId) => true;
  @override
  SessionLinkState linkState(String sessionId) => SessionLinkState.connected;
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #messages) return Future.value(list);
    if (invocation.memberName == #markRead ||
        invocation.memberName == #purgeBurned) {
      return Future<int>.value(0);
    }
    return super.noSuchMethod(invocation);
  }
}

class _Pairing extends Fake implements PairingManager {
  final _invitation = InvitationCode(
    publicKey: Uint8List.fromList(List.generate(32, (i) => i * 7 % 256)),
    token: Uint8List.fromList(List.generate(16, (i) => i * 13 % 256)),
    expiry: 1900000000,
  );

  @override
  final List<IncomingPairRequest> incomingRequests = const [
    IncomingPairRequest(inviteId: 'x', name: '朋友的电脑', safetyCode: _safetyCode),
  ];
  @override
  final List<OutgoingJoin> joins = [
    OutgoingJoin(inviteId: 'y', status: PairingStatus.values.first),
  ];
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  Stream<PairingNotice> get notices => const Stream.empty();
  @override
  bool get membersOnly => false;
  @override
  InvitationCode? get openInvitation => _invitation;
  @override
  Future<InvitationCode> ensureInvitation() async => _invitation;
  @override
  bool isRegistered(InvitationCode invitation) => true;
}

class _Autostart extends Fake implements Autostart {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<bool>.value(true);
}

class _Updater extends Fake implements AppUpdater {
  @override
  InstallKind get kind => InstallKind.values.first;
  @override
  Future<String?> latestVersion() async => '9.9.9';
}

class _Calls extends Fake implements CallService {}

int _nextId = 0;

ChatMessage _message(
  bool sent, {
  String? text,
  FileOffer? file,
  CallRecord? call,
  OutgoingStatus status = OutgoingStatus.delivered,
  bool burn = false,
  String? id,
}) => ChatMessage(
  id: id ?? 'm${_nextId++}',
  isSent: sent,
  timestamp: 1,
  text: text,
  file: file,
  call: call,
  status: sent ? status : null,
  burn: burn,
);

FileOffer _offer(String name) => FileOffer(
  fileId: FileOffer.newFileId(),
  name: name,
  size: 48200,
  keys: FileKeys.random(),
  hash: Uint8List(FileCipher.hashLength),
  via: FileTransferVia.r2,
);

List<ChatMessage> _texts() => [
  _message(false, text: '周末去湖边走走吗'),
  _message(false, text: '地图 https://maps.example.com/lake'),
  _message(true, text: '看这个 https://example.com/plan'),
  _message(true, text: '看完就没了', burn: true),
  _message(false, text: '好的', burn: true),
  for (final status in OutgoingStatus.values)
    _message(true, text: '状态 ${status.name}', status: status),
  for (final sent in [true, false])
    for (final outcome in [CallOutcome.completed, CallOutcome.failed])
      _message(
        sent,
        call: CallRecord(
          outgoing: sent,
          outcome: outcome,
          duration: const Duration(minutes: 3),
        ),
      ),
];

ChatScreen _chat(
  List<ChatMessage> messages, {
  _Files? files,
  ChatDrafts? drafts,
  Contact? contact,
  VoidCallback? onBack,
}) => ChatScreen(
  contactName: (contact ?? _people.first).name,
  contact: contact ?? _people.first,
  messaging: _Messaging(messages),
  files: files ?? _Files(),
  drafts: drafts ?? ChatDrafts(),
  fileExists: (path) async => !path.contains('missing'),
  onBack: onBack,
);

Widget _home({Widget Function(Contact, VoidCallback?)? chat}) =>
    ContactsListScreen(
      loadContacts: () async => _people,
      loadUnread: () async => {'session-b': 3},
      isOnline: (contact) => contact.deviceId != 'c',
      updates: const Stream.empty(),
      chatBuilder:
          chat ??
          (contact, back) => _chat(_texts(), contact: contact, onBack: back),
    );

Widget _callBars() {
  final started = DateTime(2026, 1, 1, 12);
  CallBar bar(
    CallPhase phase, {
    bool muted = false,
    bool reconnecting = false,
    bool details = false,
  }) => CallBar(
    calls: _Calls(),
    snapshot: CallSnapshot(
      phase: phase,
      contact: _people.first,
      muted: muted,
      reconnecting: reconnecting,
      remoteRinging: false,
      isOutgoing: phase == CallPhase.outgoing,
      connectedAt: started,
      endReason: phase == CallPhase.ended ? CallEndReason.values.first : null,
    ),
    path: IcePathType.lan,
    micLevel: .6,
    showDetails: details,
    onToggleDetails: () {},
    audioStats: const CallAudioStats(
      playoutDevice: '扬声器',
      bytesSent: 1,
      bytesReceived: 1,
      localLevel: .4,
      remoteLevel: .3,
    ),
    now: started.add(const Duration(minutes: 12)),
  );
  return Scaffold(
    body: Column(
      children: [
        bar(CallPhase.incoming),
        bar(CallPhase.outgoing),
        bar(CallPhase.connecting),
        bar(CallPhase.active, details: true),
        bar(CallPhase.active, muted: true),
        bar(CallPhase.active, reconnecting: true),
        bar(CallPhase.ended),
      ],
    ),
  );
}

final _shot = GlobalKey();

/// 和 [WhisperApp] 一样的主题设置，最后一个测试查两边一致。
Future<void> _show(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1000, 1100);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeAnimationStyle: AnimationStyle.noAnimation,
        home: home,
      ),
    ),
  );
  await _settle(tester);
}

/// 转圈会一直动，不能用 pumpAndSettle；每次走一样多的时间，转到的位置才一样。
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
}

Future<void> _switchTo(WidgetTester tester, Brightness brightness) async {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  await _settle(tester);
}

Future<Uint8List> _pixels(WidgetTester tester) async {
  final boundary =
      _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData();
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

BuildContext _homeContext(WidgetTester tester) =>
    tester.element(find.byType(ContactsListScreen));

void main() {
  late Directory dir;
  late String photo;
  late String document;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    PackageInfo.setMockInitialValues(
      appName: 'whisper',
      packageName: 'whisper',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    dir = await Directory.systemTemp.createTemp('whisper_theme_');
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 120, 80),
      Paint()..color = const Color(0xFF3E6FA8),
    );
    final image = await recorder.endRecording().toImage(120, 80);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    photo = '${dir.path}/湖边.png';
    document = '${dir.path}/预算.xlsx';
    File(photo).writeAsBytesSync(png!.buffer.asUint8List());
    File(document).writeAsBytesSync(List.filled(100, 1));
  });

  tearDownAll(() => dir.delete(recursive: true));

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  /// 每个测试的收尾：把界面拆掉，等它的定时器走完。
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    debugDefaultTargetPlatformOverride = null;
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    tester.view.reset();
  }

  /// 打开对话框之类：先有主界面，再从它那里弹出来。
  Future<void> Function(WidgetTester) over(void Function(BuildContext) open) =>
      (tester) async {
        await _show(tester, _home());
        open(_homeContext(tester));
        await _settle(tester);
      };

  Future<void> rightClick(WidgetTester tester, Finder finder) async {
    await tester.tapAt(
      tester.getCenter(finder),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await _settle(tester);
  }

  TestGesture? sharedMouse;
  final scenes = <String, Future<void> Function(WidgetTester)>{
    '主界面和聊天': (tester) async {
      await _show(tester, _home());
      await tester.tap(find.widgetWithText(ContactItem, '林小满'));
      await _settle(tester);
    },
    '聊天里的文件卡': (tester) => _show(
      tester,
      _chat(
        [
          _message(false, file: _offer('已保存.xlsx'), id: 'saved'),
          _message(false, file: _offer('没下载.zip'), id: 'new'),
          _message(false, file: _offer('下载中.pdf'), id: 'busy'),
          _message(false, file: _offer('失败.m4a'), id: 'failed'),
          _message(false, file: _offer('湖边.png'), id: 'photo'),
          _message(false, file: _offer('生日.mp4'), id: 'video'),
          _message(true, file: _offer('已发.xlsx'), id: 'sent'),
          _message(true, file: _offer('找不到.pdf'), id: 'gone'),
        ],
        files: _Files(
          paths: {
            'saved': document,
            'photo': photo,
            'video': document,
            'sent': document,
            'gone': '${dir.path}/missing',
          },
          down: {
            'busy': _Transfer('下载中.pdf', isUpload: false),
            'failed': _Transfer('失败.m4a', isUpload: false, error: 'network'),
          },
        ),
      ),
    ),
    '传输条和附件栏': (tester) async {
      final drafts = ChatDrafts();
      await tester.runAsync(() => drafts.of('a').addPaths([photo, document]));
      await _show(
        tester,
        _chat(
          _texts(),
          drafts: drafts,
          files: _Files(
            inc: [
              _Transfer('待接受.mp4', isUpload: false, needsAccept: true),
              _Transfer('接收中.pdf', isUpload: false),
            ],
            up: [
              _Transfer('发送中.zip'),
              _Transfer('发送失败.pdf', error: 'x'),
            ],
            waiting: [_Queued()],
          ),
        ),
      );
    },
    '关于': over(
      (context) => showAboutWhisperDialog(
        context,
        appearance: Appearance(
          file: () async => throw StateError('不存'),
          titleBar: (_) async {},
        ),
        autostart: _Autostart(),
        updater: _Updater(),
        openLogFolder: () async {},
      ),
    ),
    '添加联系人，有人请求': over(
      (context) => showPairingDialog(context, manager: _Pairing()),
    ),
    '安全码': over(
      (context) =>
          showSafetyCodeDialog(context, _people[1], save: (_) async {}),
    ),
    '不可恢复操作的确认框': over(
      (context) => showTermConfirm(
        context,
        title: '删除？',
        body: '不能恢复。',
        confirmLabel: '删除',
        danger: true,
      ),
    ),
    '联系人的右键菜单': (tester) async {
      await _show(tester, _home());
      await rightClick(tester, find.widgetWithText(ContactItem, '周大海'));
      // 同一个测试里会打开几次，鼠标只加一次
      final mouse = sharedMouse ??= await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(tester.getCenter(find.text('删除联系人…')));
      await _settle(tester);
    },
    '消息文字的右键菜单': (tester) async {
      await _show(tester, _chat(_texts()));
      await rightClick(tester, find.textContaining('周末去湖边'));
      expect(find.text(kCopyLabel), findsOneWidget);
    },
    '普通提示和出错提示': (tester) async {
      await _show(tester, _home());
      showToast(_homeContext(tester), '没做成', error: true);
      await _settle(tester);
    },
    '通话条的各种状态': (tester) => _show(tester, _callBars()),
  };

  for (final MapEntry(key: name, value: open) in scenes.entries) {
    testWidgets('切换后不残留旧颜色：$name', (tester) async {
      Future<Uint8List> shoot(Brightness from, Brightness to) async {
        tester.platformDispatcher.platformBrightnessTestValue = from;
        await tester.pumpWidget(const SizedBox());
        await open(tester);
        await _switchTo(tester, to);
        return _pixels(tester);
      }

      final dark = await shoot(Brightness.dark, Brightness.dark);
      final light = await shoot(Brightness.light, Brightness.light);
      expect(listEquals(dark, light), isFalse, reason: '两套颜色画出来应该不一样');
      final toLight = await shoot(Brightness.dark, Brightness.light);
      expect(listEquals(toLight, light), isTrue, reason: '深色切到浅色');
      final toDark = await shoot(Brightness.light, Brightness.dark);
      expect(listEquals(toDark, dark), isTrue, reason: '浅色切到深色');
      await finish(tester);
    });
  }

  testWidgets('切换后输入框的字、选区、焦点、附件和滚动位置都在', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    final drafts = ChatDrafts();
    await tester.runAsync(() => drafts.of('a').addPaths([photo, document]));
    await _show(
      tester,
      _home(
        chat: (contact, back) => _chat(
          [..._texts(), ..._texts(), ..._texts()],
          contact: contact,
          drafts: drafts,
          onBack: back,
        ),
      ),
    );
    await tester.tap(find.widgetWithText(ContactItem, '林小满'));
    await _settle(tester);
    final input = find.byType(TextField);
    await tester.enterText(input, '第一行\n第二行');
    final controller = tester.widget<TextField>(input).controller!;
    controller.selection = const TextSelection(baseOffset: 1, extentOffset: 5);
    final list = find.descendant(
      of: find.byType(ChatScreen),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ListView && widget.scrollDirection == Axis.vertical,
      ),
    );
    await tester.drag(list, const Offset(0, 300));
    await _settle(tester);
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;
    final before = offset();
    final focus = FocusManager.instance.primaryFocus;

    for (final brightness in [Brightness.light, Brightness.dark]) {
      await _switchTo(tester, brightness);
      expect(tester.widget<TextField>(input).controller, same(controller));
      expect(controller.text, '第一行\n第二行');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 1, extentOffset: 5),
      );
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(drafts.of('a').attachments, hasLength(2));
      expect(offset(), before);
    }
    await finish(tester);
  });

  testWidgets('切换后对话框还开着，里面填的字还在', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await over((context) => showPairingDialog(context, manager: _Pairing()))(
      tester,
    );
    final code = find.widgetWithText(TextField, '对方发来的邀请码');
    await tester.enterText(code, 'ABCDEF');
    await _switchTo(tester, Brightness.light);
    expect(find.byType(TermDialog), findsOneWidget);
    expect(find.text('ABCDEF'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('切换后消息里选中的字还选着', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await _show(tester, _chat(_texts()));
    final text = find.descendant(
      of: find.widgetWithText(MessageText, '周末去湖边走走吗'),
      matching: find.byType(EditableText),
    );
    tester
        .state<EditableTextState>(text)
        .userUpdateTextEditingValue(
          tester
              .state<EditableTextState>(text)
              .textEditingValue
              .copyWith(
                selection: const TextSelection(baseOffset: 0, extentOffset: 4),
              ),
          SelectionChangedCause.drag,
        );
    await _switchTo(tester, Brightness.light);
    expect(
      tester.state<EditableTextState>(text).textEditingValue.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
    await finish(tester);
  });

  testWidgets('看大图不跟着系统变，两种模式画出来一样', (tester) async {
    final busy = BusyController();
    addTearDown(busy.dispose);
    Future<Uint8List> shoot(Brightness from, Brightness to) async {
      tester.platformDispatcher.platformBrightnessTestValue = from;
      await tester.pumpWidget(const SizedBox());
      await over(
        (context) => unawaited(
          showImageViewer(
            context,
            images: [ViewerImage(id: '1', path: photo, name: '湖边.png')],
            initial: 0,
            busyOf: (_) => busy,
            onCopy: (_) async {},
            onSave: (_) async {},
          ),
        ),
      )(tester);
      // 这里弹的提示也是深色
      showToast(_homeContext(tester), '已复制');
      await _settle(tester);
      await _switchTo(tester, to);
      expect(find.byType(ImageViewer), findsOneWidget);
      return _pixels(tester);
    }

    final dark = await shoot(Brightness.dark, Brightness.dark);
    final light = await shoot(Brightness.light, Brightness.light);
    final switched = await shoot(Brightness.dark, Brightness.light);
    expect(listEquals(dark, light), isTrue);
    expect(listEquals(dark, switched), isTrue);
    await finish(tester);
  });

  testWidgets('视频卡片的画面区不跟着系统变，平时、悬停、按下、进行中都一样', (tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final screen = find.byKey(const ValueKey('video-screen'));

    /// 画面区（避开圆角和按下时缩小的边）和整个窗口的像素。
    Future<(List<int>, Uint8List)> shoot(
      Brightness from,
      Brightness to,
      String state,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = from;
      await tester.pumpWidget(const SizedBox());
      await mouse.moveTo(Offset.zero);
      await _show(
        tester,
        Center(
          child: VideoMessageCard(
            name: '生日.mp4',
            size: 9000,
            onPlay: () {},
            busy: state == '进行中',
          ),
        ),
      );
      final area = tester.getRect(screen).deflate(8);
      if (state == '悬停' || state == '按下') await mouse.moveTo(area.center);
      if (state == '按下') await mouse.down(area.center);
      await _settle(tester);
      await _switchTo(tester, to);
      // 停久了会弹出悬停说明盖在画面上，它是跟着系统的，先收起来
      Tooltip.dismissAllToolTips();
      await _settle(tester);
      expect(find.text('用系统播放器打开'), findsNothing);
      final all = await _pixels(tester);
      if (state == '按下') await mouse.up();
      return (
        [
          for (var y = area.top.ceil(); y < area.bottom.floor(); y++)
            ...all.sublist(
              (y * 1000 + area.left.ceil()) * 4,
              (y * 1000 + area.right.floor()) * 4,
            ),
        ],
        all,
      );
    }

    final seen = <List<int>>[];
    for (final state in ['平时', '悬停', '按下', '进行中']) {
      final (dark, darkAll) = await shoot(
        Brightness.dark,
        Brightness.dark,
        state,
      );
      final (light, lightAll) = await shoot(
        Brightness.light,
        Brightness.light,
        state,
      );
      final (switched, _) = await shoot(
        Brightness.dark,
        Brightness.light,
        state,
      );
      expect(listEquals(dark, light), isTrue, reason: state);
      expect(listEquals(dark, switched), isTrue, reason: '$state，切换后');
      expect(listEquals(darkAll, lightAll), isFalse, reason: '外框和文字照旧跟着系统');
      // 角上是画面底色
      expect(Color.fromARGB(255, dark[0], dark[1], dark[2]), AppColors.dark.bg);
      for (final other in seen) {
        expect(listEquals(dark, other), isFalse, reason: '$state 要看得出来');
      }
      seen.add(dark);
    }
    await finish(tester);
  });

  testWidgets('二维码在两种模式下都是白底深码', (tester) async {
    for (final brightness in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      await tester.pumpWidget(const SizedBox());
      await over((context) => showPairingDialog(context, manager: _Pairing()))(
        tester,
      );
      final area = tester.getRect(find.byType(QrImageView)).deflate(12);
      final pixels = await _pixels(tester);
      final seen = <Color, int>{};
      for (var y = area.top.ceil(); y < area.bottom; y++) {
        for (var x = area.left.ceil(); x < area.right; x++) {
          final i = (y * 1000 + x) * 4;
          final color = Color.fromARGB(
            255,
            pixels[i],
            pixels[i + 1],
            pixels[i + 2],
          );
          seen[color] = (seen[color] ?? 0) + 1;
        }
      }
      final common = seen.keys.toList()
        ..sort((a, b) => seen[b]!.compareTo(seen[a]!));
      expect(common.take(2).toSet(), {
        AppColors.qrBackground,
        AppColors.qrForeground,
      }, reason: '$brightness');
    }
    await finish(tester);
  });

  testWidgets('选了浅色或深色就不跟系统，跟随系统才跟；直接换不渐变', (tester) async {
    final appearance = ValueNotifier(ThemeMode.system);
    addTearDown(appearance.dispose);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(WhisperApp(appearance: appearance));
    final home = _homeContext(tester);
    AppColors shown() => Theme.of(home).extension<AppColors>()!;

    for (final (mode, onLight, onDark) in [
      (ThemeMode.system, AppColors.light, AppColors.dark),
      (ThemeMode.dark, AppColors.dark, AppColors.dark),
      (ThemeMode.light, AppColors.light, AppColors.light),
      (ThemeMode.system, AppColors.light, AppColors.dark),
    ]) {
      appearance.value = mode;
      for (final (system, colors) in [
        (Brightness.light, onLight),
        (Brightness.dark, onDark),
        (Brightness.light, onLight),
      ]) {
        tester.platformDispatcher.platformBrightnessTestValue = system;
        await tester.pump();
        expect(shown(), same(colors), reason: '$mode，系统 $system');
      }
      // 换外观不重建页面，里面的内容才留得住
      expect(_homeContext(tester), same(home));
    }
    await finish(tester);
  });
}
