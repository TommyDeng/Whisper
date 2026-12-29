import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/call/call_audio.dart';
import 'package:whisper/call/call_service.dart';
import 'package:whisper/contact/contact.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/call_overlay.dart';
import 'package:whisper/voice/ice_strategy.dart';

Contact _contact() => Contact(
  deviceId: 'bob',
  name: 'Bob',
  x25519PublicKeyBase64: 'k',
  ed25519PublicKeyBase64: 'e',
  safetyCode: 'code',
  isVerified: false,
  createdAt: 1,
  lastMessageTime: 0,
  sessionId: 'session-call-bar',
  peerRole: 'a',
);

class _NoTransport implements CallTransport {
  @override
  Future<String?> send(Contact contact, String body) async => null;

  @override
  Stream<IncomingCallSignal> get incoming => const Stream.empty();

  @override
  Stream<({String sessionId, String id})> get dropped => const Stream.empty();
}

void main() {
  final calls = CallService(
    transport: _NoTransport(),
    createMedia: (_) => throw UnimplementedError(),
  );

  testWidgets('通话中输入框仍可输入，通话条只在顶部', (tester) async {
    const inputKey = Key('chat-input');
    final now = DateTime(2026, 1, 1, 12, 0, 30);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Column(
            children: [
              CallBar(
                calls: calls,
                snapshot: CallSnapshot(
                  phase: CallPhase.active,
                  contact: _contact(),
                  muted: false,
                  connectedAt: DateTime(2026, 1, 1, 12),
                ),
                path: IcePathType.lan,
                now: now,
              ),
              const Expanded(
                child: TextField(
                  key: inputKey,
                  decoration: InputDecoration(hintText: '输入消息...'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('00:30'), findsOneWidget);
    expect(find.text('端到端加密 · 局域网直连'), findsOneWidget);
    expect(find.text('挂断'), findsOneWidget);
    // 电平和静音收在“音量”面板里，条上没有
    expect(find.text('音量'), findsOneWidget);
    expect(find.text('静音'), findsNothing);
    expect(find.byType(AudioLevelBar), findsNothing);

    await tester.enterText(find.byKey(inputKey), '通话时也能发消息');
    expect(find.text('通话时也能发消息'), findsOneWidget);
  });

  testWidgets('来电横幅有接听和拒接，不挡住输入', (tester) async {
    const inputKey = Key('chat-input');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Column(
            children: [
              CallBar(
                calls: calls,
                snapshot: CallSnapshot(
                  phase: CallPhase.incoming,
                  contact: _contact(),
                ),
                path: null,
              ),
              const Expanded(child: TextField(key: inputKey)),
            ],
          ),
        ),
      ),
    );
    expect(find.text('语音来电'), findsOneWidget);
    expect(find.text('接听'), findsOneWidget);
    expect(find.text('拒接'), findsOneWidget);
    await tester.enterText(find.byKey(inputKey), 'hi');
    expect(find.text('hi'), findsOneWidget);
  });

  testWidgets('来电、呼叫、接通、重连、结束，通话条都一样高', (tester) async {
    final heights = <CallPhase, double>{};
    for (final phase in CallPhase.values) {
      if (phase == CallPhase.idle) continue;
      for (final reconnecting in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: Column(
                children: [
                  CallBar(
                    calls: calls,
                    snapshot: CallSnapshot(
                      phase: phase,
                      contact: _contact(),
                      reconnecting: reconnecting,
                      connectedAt: DateTime(2026, 1, 1, 12),
                    ),
                    path: IcePathType.lan,
                    now: DateTime(2026, 1, 1, 12, 0, 30),
                  ),
                ],
              ),
            ),
          ),
        );
        heights[phase] = tester.getSize(find.byType(CallBar)).height;
        expect(heights[phase], 68, reason: '$phase');
      }
    }
  });

  testWidgets('最窄的窗口里通话时长也显示得全', (tester) async {
    tester.view.physicalSize = const Size(480, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: CallBar(
            calls: calls,
            snapshot: CallSnapshot(
              phase: CallPhase.active,
              contact: _contact(),
              muted: true,
              connectedAt: DateTime(2026, 1, 1, 12),
            ),
            path: IcePathType.lan,
            now: DateTime(2026, 1, 1, 12, 12, 5),
          ),
        ),
      ),
    );
    final duration = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text('12:05'), matching: find.byType(RichText)),
    );
    expect(duration.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放设备写在“详情”里，不用悬停；没展开时不显示', (tester) async {
    Widget bar(CallAudioStats stats, {bool showDetails = true}) => MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: CallBar(
          calls: calls,
          snapshot: CallSnapshot(
            phase: CallPhase.active,
            contact: _contact(),
            muted: false,
            connectedAt: DateTime(2026, 1, 1, 12),
          ),
          path: IcePathType.lan,
          audioStats: stats,
          showDetails: showDetails,
          onToggleDetails: () {},
          now: DateTime(2026, 1, 1, 12, 0, 30),
        ),
      ),
    );

    const stats = CallAudioStats(playoutDevice: '扬声器 (Realtek(R) Audio)');
    await tester.pumpWidget(bar(stats, showDetails: false));
    expect(find.textContaining('播放设备'), findsNothing);
    expect(find.text('详情'), findsOneWidget);

    await tester.pumpWidget(bar(stats));
    expect(find.text('播放设备：扬声器 (Realtek(R) Audio)'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);

    // 还没选定设备时不显示这一行
    await tester.pumpWidget(bar(const CallAudioStats()));
    expect(find.textContaining('播放设备'), findsNothing);
  });

  testWidgets('“音量”图标不点开也看得出闭麦或给对方静音，闭麦优先', (tester) async {
    Future<Icon> icon(CallSnapshot snapshot) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: CallBar(calls: calls, snapshot: snapshot, path: null),
          ),
        ),
      );
      return tester.widget<Icon>(
        find.descendant(
          of: find.widgetWithText(TextButton, '音量'),
          matching: find.byType(Icon),
        ),
      );
    }

    final base = CallSnapshot(phase: CallPhase.active, contact: _contact());
    final amber = AppColors.dark.amber;
    final cases = [
      (base, Icons.volume_up, null),
      (base.copyWith(micVolume: 0.5, peerVolume: 0.5), Icons.volume_up, null),
      (base.copyWith(muted: true), Icons.mic_off, amber),
      (base.copyWith(micVolume: 0), Icons.mic_off, amber),
      (base.copyWith(peerMuted: true), Icons.volume_off, amber),
      (base.copyWith(peerVolume: 0), Icons.volume_off, amber),
      (base.copyWith(muted: true, peerMuted: true), Icons.mic_off, amber),
    ];
    for (final (snapshot, expected, color) in cases) {
      final shown = await icon(snapshot);
      expect((shown.icon, shown.color), (expected, color));
    }
  });
}
