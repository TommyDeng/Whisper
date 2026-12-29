// 通话条的行为：立刻出现、滑入滑出、不动下面的聊天区、键盘能用。
import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/call/call_audio.dart';
import 'package:whisper/call/call_service.dart';
import 'package:whisper/call/call_signal.dart';
import 'package:whisper/contact/contact.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/call_overlay.dart';
import 'package:whisper/voice/ice_strategy.dart';

/// 网络和音频都永远不返回：界面不能等它们。
class _StuckTransport implements CallTransport {
  final incomingSignals = StreamController<IncomingCallSignal>.broadcast();
  final List<String> sentKinds = [];

  @override
  Future<String?> send(Contact contact, String body) {
    sentKinds.add(CallSignal.decode(body)!.kind);
    return Completer<String?>().future;
  }

  @override
  Stream<IncomingCallSignal> get incoming => incomingSignals.stream;

  @override
  Stream<({String sessionId, String id})> get dropped => const Stream.empty();
}

class _StuckMedia implements CallMedia {
  static Future<T> _never<T>() => Completer<T>().future;

  @override
  Future<String> createOffer() => _never();
  @override
  Future<String> acceptOffer(String sdp) => _never();
  @override
  Future<void> acceptAnswer(String sdp) => _never();
  @override
  Future<String> restartOffer() => _never();
  @override
  Future<String> acceptRestartOffer(String sdp) => _never();
  @override
  Future<void> addCandidate(CallCandidate candidate) async {}
  @override
  Stream<CallCandidate> get candidates => const Stream.empty();
  @override
  Stream<CallMediaState> get states => const Stream.empty();
  @override
  void setMuted(bool value) {}
  @override
  void setRemoteVolume(double value) {}
  @override
  Future<void> close() async {}
}

final _bob = Contact(
  deviceId: 'bob',
  name: 'Bob',
  x25519PublicKeyBase64: 'k',
  ed25519PublicKeyBase64: 'e',
  safetyCode: 'code',
  isVerified: false,
  createdAt: 1,
  lastMessageTime: 0,
  sessionId: 'session-call-shell',
  peerRole: 'a',
);

/// 代替聊天区：一个输入框加一个能滚动的列表，数自己被新建了几次。
class _FakeChat extends StatefulWidget {
  const _FakeChat({required this.onCall});

  final VoidCallback onCall;
  static int created = 0;

  @override
  State<_FakeChat> createState() => _FakeChatState();
}

class _FakeChatState extends State<_FakeChat> {
  final text = TextEditingController();
  final focus = FocusNode();
  final scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _FakeChat.created++;
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextButton(onPressed: widget.onCall, child: const Text('语音通话')),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            itemExtent: 40,
            itemCount: 100,
            itemBuilder: (_, index) => Text('第 $index 条'),
          ),
        ),
        TextField(controller: text, focusNode: focus),
      ],
    ),
  );
}

void main() {
  late _StuckTransport transport;
  late CallService calls;
  late int mediaCreated;

  setUp(() {
    _FakeChat.created = 0;
    mediaCreated = 0;
  });

  /// 要在测试体里建：setUp 不在假时钟里，那时订阅的流到不了界面。
  void createCalls(WidgetTester tester) {
    transport = _StuckTransport();
    calls = CallService(
      transport: transport,
      createMedia: (_) {
        mediaCreated++;
        return _StuckMedia();
      },
    );
    // 信令永远发不完，不能等 dispose 返回。
    addTearDown(() => unawaited(calls.dispose()));
  }

  Future<void> pumpApp(WidgetTester tester) async {
    createCalls(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => StreamBuilder<CallSnapshot>(
          stream: calls.changes,
          initialData: calls.snapshot,
          builder: (context, snapshot) => CallShell(
            calls: calls,
            snapshot: snapshot.data!,
            micLevel: 0.5,
            audioStats: const CallAudioStats(remoteLevel: 0.5),
            child: child!,
          ),
        ),
        home: _FakeChat(onCall: () => unawaited(calls.start(_bob))),
      ),
    );
  }

  /// Bob 打进来，等通话条完全滑出来。
  Future<void> ring(WidgetTester tester) async {
    transport.incomingSignals.add(
      IncomingCallSignal(_bob, CallSignal.offer('in-1', 'sdp').encode()),
    );
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('语音来电'), findsOneWidget);
  }

  double barHeight(WidgetTester tester) =>
      tester.getSize(find.byType(SizeTransition)).height;

  testWidgets('点“语音通话”，下一帧就有通话条和“挂断”', (tester) async {
    await pumpApp(tester);
    expect(find.byType(CallBar), findsNothing);
    expect(barHeight(tester), 0);

    await tester.tap(find.text('语音通话'));
    await tester.pump();
    expect(find.text('正在呼叫…'), findsOneWidget);
    expect(find.text('挂断'), findsOneWidget);
    expect(barHeight(tester), greaterThan(0));
  });

  testWidgets('点“接听”，下一帧就是“正在接通…”和“挂断”，网络和麦克风都没返回也一样', (tester) async {
    await pumpApp(tester);
    await ring(tester);

    await tester.tap(find.text('接听'));
    await tester.pump();
    expect(find.text('正在接通…'), findsOneWidget);
    expect(find.text('挂断'), findsOneWidget);
    expect(find.text('接听'), findsNothing);
    unawaited(calls.hangup());
    await tester.pumpAndSettle();
  });

  testWidgets('连点三次“接听”只接一次，连点三次“挂断”只发一次', (tester) async {
    await pumpApp(tester);
    await ring(tester);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('接听'));
    }
    await tester.pumpAndSettle();
    expect(mediaCreated, 1);

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('挂断'));
    }
    await tester.pumpAndSettle();
    expect(transport.sentKinds.where((kind) => kind == CallSignal.kindEnd), hasLength(1));
  });

  testWidgets('滑入滑出都是 200 ms；挂断后马上开始收，收的过程中点不到', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('语音通话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final partial = barHeight(tester);
    await tester.pump(const Duration(milliseconds: 150));
    final full = barHeight(tester);
    expect(partial, lessThan(full));
    await tester.pump(const Duration(milliseconds: 100));
    expect(barHeight(tester), full);

    await tester.tap(find.text('挂断'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(barHeight(tester), inExclusiveRange(0, full));
    expect(find.text('挂断').hitTestable(), findsNothing);
    await tester.pump(const Duration(milliseconds: 101));
    await tester.pump();
    expect(barHeight(tester), 0);
    expect(find.byType(CallBar), findsNothing);
  });

  testWidgets('点“拒接”立刻收起，不留“已拒接”', (tester) async {
    await pumpApp(tester);
    await ring(tester);
    await tester.tap(find.text('拒接'));
    await tester.pumpAndSettle();
    expect(calls.snapshot.phase, CallPhase.ended);
    expect(find.byType(CallBar), findsNothing);
  });

  testWidgets('对方挂断：留着原因，点“关闭”才收', (tester) async {
    await pumpApp(tester);
    await ring(tester);
    transport.incomingSignals.add(
      IncomingCallSignal(_bob, CallSignal.end('in-1', CallSignal.reasonHangup).encode()),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(calls.snapshot.phase, CallPhase.ended);
    expect(find.text('关闭'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(CallBar), findsNothing);
  });

  testWidgets('来电、接听、挂断都不动聊天区：字、光标、焦点、滚动位置不变', (tester) async {
    await pumpApp(tester);
    final chat = tester.state<_FakeChatState>(find.byType(_FakeChat));
    chat.scroll.jumpTo(400);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '打到一半的字');
    chat.text.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();

    void unchanged(String when) {
      expect(_FakeChat.created, 1, reason: when);
      expect(chat.mounted, isTrue, reason: when);
      expect(chat.text.text, '打到一半的字', reason: when);
      expect(chat.text.selection.baseOffset, 3, reason: when);
      expect(chat.focus.hasFocus, isTrue, reason: when);
      expect(chat.scroll.offset, 400, reason: when);
    }

    // 桌面端用鼠标点：点在输入框外面默认会让它失焦。
    Future<void> click(String label, {bool first = false}) async {
      final target = find.text(label);
      await tester.tap(
        first ? target.first : target,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }

    await ring(tester);
    unchanged('来电');
    await click('接听');
    unchanged('接听');
    await click('音量');
    unchanged('打开音量');
    await click('静音', first: true);
    unchanged('闭麦');
    await tester.drag(
      find.byType(Slider).last,
      const Offset(-60, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    unchanged('调对方音量');
    expect(calls.snapshot.muted, isTrue);
    expect(calls.snapshot.peerVolume, lessThan(1));
    await click('音量');
    unchanged('收起音量');
    await click('挂断');
    unchanged('挂断');
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('Tab 能走到通话条的按钮，回车能按；收起后焦点回到输入框', (tester) async {
    await pumpApp(tester);
    final chat = tester.state<_FakeChatState>(find.byType(_FakeChat));
    await tester.tap(find.byType(TextField));
    await ring(tester);
    expect(chat.focus.hasFocus, isTrue);

    bool focused(String label) {
      final node = FocusManager.instance.primaryFocus;
      final context = node?.context;
      if (context == null) return false;
      return find
          .descendant(
            of: find.byElementPredicate((element) => element == context),
            matching: find.text(label),
          )
          .evaluate()
          .isNotEmpty;
    }

    Future<void> tabTo(String label) async {
      for (var i = 0; i < 20 && !focused(label); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(label), isTrue, reason: 'Tab 走不到“$label”');
    }

    await tabTo('拒接');
    await tabTo('接听');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('正在接通…'), findsOneWidget);

    await tabTo('详情');
    await tabTo('音量');
    await tabTo('挂断');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(CallBar), findsNothing);
    expect(chat.focus.hasFocus, isTrue);
  });

  testWidgets('有通话条时 Tab 和 Shift+Tab 都能走完整圈，对话框里也走得到', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byType(TextField));
    await ring(tester);

    Future<List<String>> lap({required bool back, required int steps}) async {
      final seen = <String>[];
      for (var i = 0; i < steps; i++) {
        if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        final context = FocusManager.instance.primaryFocus!.context!;
        final label = find
            .descendant(
              of: find.byElementPredicate((element) => element == context),
              matching: find.byType(Text),
            )
            .evaluate();
        seen.add(label.isEmpty ? '输入框' : (label.first.widget as Text).data!);
      }
      return seen;
    }

    expect(await lap(back: false, steps: 5), ['拒接', '接听', '语音通话', '输入框', '拒接']);
    expect(await lap(back: true, steps: 4), ['输入框', '语音通话', '接听', '拒接']);

    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(_FakeChat)),
        builder: (_) => AlertDialog(
          actions: [TextButton(onPressed: () {}, child: const Text('好'))],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await lap(back: false, steps: 4), ['好', '拒接', '接听', '好']);
    unawaited(calls.decline());
    await tester.pumpAndSettle();
  });

  testWidgets('诊断信息默认收起，点“详情”展开，再点收起；下一通又是收起的', (tester) async {
    await pumpApp(tester);
    Future<void> start() async {
      await tester.tap(find.text('语音通话'));
      await tester.pumpAndSettle();
    }

    final stats = find.text(
      const CallAudioStats(remoteLevel: 0.5).compactLabel,
    );
    await start();
    expect(stats, findsNothing);
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(stats, findsOneWidget);
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(stats, findsNothing);

    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('挂断'));
    await tester.pumpAndSettle();
    await start();
    expect(stats, findsNothing);
  });

  group('音量面板', () {
    final panel = find.byType(CallVolumePanel);

    Future<void> open(WidgetTester tester) async {
      await tester.tap(find.text('语音通话'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      await tester.tap(find.text('音量'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    }

    double level(WidgetTester tester, int index) =>
        tester.widget<AudioLevelBar>(find.byType(AudioLevelBar).at(index)).level;

    testWidgets('两行各自静音、调音量，电平跟着变；不推动聊天区', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('语音通话'));
      await tester.pumpAndSettle();
      final chatTop = tester.getTopLeft(find.byType(_FakeChat));
      await tester.tap(find.text('音量'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(_FakeChat)), chatTop);
      expect(find.text('100%'), findsNWidgets(2));
      expect((level(tester, 0), level(tester, 1)), (0.5, 0.5));

      // 点滑块正中间是 50%；麦克风电平乘上音量，对方的电平本来就是调过之后的
      await tester.tap(find.byType(Slider).first);
      await tester.pumpAndSettle();
      expect(calls.snapshot.micVolume, 0.5);
      expect(calls.snapshot.peerVolume, 1);
      expect(find.text('50%'), findsOneWidget);
      expect((level(tester, 0), level(tester, 1)), (0.25, 0.5));

      await tester.tap(find.text('静音').last);
      await tester.pumpAndSettle();
      expect(calls.snapshot.peerMuted, isTrue);
      expect(calls.snapshot.muted, isFalse);
      expect(level(tester, 1), 0);

      await tester.tap(find.text('静音'));
      await tester.pumpAndSettle();
      expect(calls.snapshot.muted, isTrue);
      expect(find.text('取消静音'), findsNWidgets(2));
      expect(level(tester, 0), 0);
      expect(panel, findsOneWidget);
    });

    testWidgets('再点“音量”、点别处、通话结束都收起；下一通是收起的', (tester) async {
      await pumpApp(tester);
      await open(tester);
      await tester.tap(find.text('音量'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);

      await tester.tap(find.text('音量'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);

      await tester.tap(find.text('音量'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('挂断'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      await open(tester);
    });

    testWidgets('键盘：音量 → 面板 → 挂断，方向键调音量，Esc 收起并还回焦点', (tester) async {
      await pumpApp(tester);
      final chat = tester.state<_FakeChatState>(find.byType(_FakeChat));
      await tester.tap(find.text('语音通话'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pump();

      Finder focused() {
        final context = FocusManager.instance.primaryFocus!.context!;
        return find.byElementPredicate((element) => element == context);
      }

      String where() {
        if (chat.focus.hasFocus) return '输入框';
        if (find
            .ancestor(of: focused(), matching: find.byType(Slider))
            .evaluate()
            .isNotEmpty) {
          return '滑块';
        }
        final text = find.descendant(of: focused(), matching: find.byType(Text));
        return tester.widget<Text>(text.first).data!;
      }

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      for (var i = 0; i < 10 && where() != '音量'; i++) {
        await press(LogicalKeyboardKey.tab);
      }
      await press(LogicalKeyboardKey.enter);
      expect(panel, findsOneWidget);

      final seen = <String>[];
      for (var i = 0; i < 5; i++) {
        await press(LogicalKeyboardKey.tab);
        seen.add(where());
      }
      expect(seen, ['静音', '滑块', '静音', '滑块', '挂断']);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(where(), '滑块');
      await press(LogicalKeyboardKey.arrowLeft);
      expect(calls.snapshot.peerVolume, lessThan(1));
      expect(calls.snapshot.micVolume, 1);

      await press(LogicalKeyboardKey.escape);
      expect(panel, findsNothing);
      expect(where(), '输入框');
    });

    testWidgets('窗口最窄 480 时面板整个在窗口里', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 560);
      addTearDown(tester.view.reset);
      await pumpApp(tester);
      await open(tester);
      final rect = tester.getRect(panel);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(480));
      expect(rect.top, greaterThanOrEqualTo(barHeight(tester) - 16));
      expect(rect.bottom, lessThanOrEqualTo(560));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('窗口最窄 480 时每种状态都放得下', (tester) async {
    createCalls(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 560);
    addTearDown(tester.view.reset);
    final contact = _bob.copyWith(name: '一个特别特别特别特别特别长的联系人名字');
    for (final snapshot in [
      CallSnapshot(phase: CallPhase.incoming, contact: contact),
      CallSnapshot(phase: CallPhase.outgoing, contact: contact),
      CallSnapshot(phase: CallPhase.connecting, contact: contact),
      CallSnapshot(
        phase: CallPhase.active,
        contact: contact,
        muted: true,
        reconnecting: true,
        connectedAt: DateTime(2026),
      ),
      CallSnapshot(
        phase: CallPhase.ended,
        contact: contact,
        endReason: CallEndReason.busy,
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Column(
              children: [
                CallBar(
                  calls: calls,
                  snapshot: snapshot,
                  path: IcePathType.zerotier,
                  showDetails: true,
                  onToggleDetails: () {},
                  audioStats: const CallAudioStats(
                    playoutDevice: '扬声器 (一块名字很长很长很长的声卡 Audio Device)',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '${snapshot.phase}');
    }
  });
}
