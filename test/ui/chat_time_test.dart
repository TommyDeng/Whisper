// 聊天里的时间：写法、哪条上面有时间行、悬停时的准确时间、过零点自己更新。
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/contact/contact_model.dart';
import 'package:whisper/files/file_cipher.dart';
import 'package:whisper/files/file_offer.dart';
import 'package:whisper/files/file_send_queue.dart';
import 'package:whisper/files/file_share_service.dart';
import 'package:whisper/messaging/call_record.dart';
import 'package:whisper/messaging/messaging_service.dart';
import 'package:whisper/relay/session_client.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/chat_draft.dart';
import 'package:whisper/ui/chat_screen.dart';
import 'package:whisper/ui/chat_text.dart';
import 'package:whisper/ui/chat_time.dart';

class _Queue extends Fake implements FileSendQueue {
  @override
  List<QueuedFile> waiting(String sessionId) => const [];
  @override
  List<QueuedFile> ask(String sessionId) => const [];
}

class _Files extends Fake implements FileShareService {
  @override
  final FileSendQueue queue = _Queue();
  @override
  Stream<String> get updates => const Stream.empty();
  @override
  List<FileTransferState> uploads(String sessionId) => const [];
  @override
  List<FileTransferState> incoming(String sessionId) => const [];
  @override
  FileTransferState? downloadState(String messageId) => null;
  @override
  Future<Map<String, String>> localPaths(String sessionId) async => const {};
}

class _Messaging extends Fake implements MessagingService {
  _Messaging(this.list);

  List<ChatMessage> list;
  final changes = StreamController<String>.broadcast(sync: true);

  @override
  Stream<String> get updates => changes.stream;
  @override
  List<ChatMessage> unsavedMessages(String sessionId) => const [];
  @override
  bool peerOnline(String sessionId) => true;
  @override
  SessionLinkState linkState(String sessionId) => SessionLinkState.connected;
  @override
  Future<List<ChatMessage>> messages(Contact contact) async => list;
  @override
  Future<void> markRead(Contact contact) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #purgeBurned
      ? Future<int>.value(0)
      : super.noSuchMethod(invocation);
}

final _contact = Contact(
  deviceId: 'a',
  name: '林小满',
  x25519PublicKeyBase64: 'q83vEjRWeJA=',
  ed25519PublicKeyBase64: 'sig',
  safetyCode: 'code',
  isVerified: true,
  createdAt: 1,
  lastMessageTime: 1,
  sessionId: 'session-a',
  peerRole: 'b',
);

ChatMessage _message(
  String id,
  DateTime time, {
  bool sent = false,
  String? text,
  bool burn = false,
  FileOffer? file,
  CallRecord? call,
}) => ChatMessage(
  id: id,
  isSent: sent,
  timestamp: time.millisecondsSinceEpoch,
  text: file == null && call == null ? text ?? id : null,
  file: file,
  call: call,
  burn: burn,
  status: sent ? OutgoingStatus.delivered : null,
);

void main() {
  // 2026-12-24 是星期四
  final now = DateTime(2026, 12, 24, 15);

  group('写法', () {
    test('今天、昨天、星期几、日期、往年、未来', () {
      for (final (time, want) in [
        (DateTime(2026, 12, 24, 14, 32), '14:32'),
        (DateTime(2026, 12, 24, 9, 5), '09:05'),
        // 比现在晚，但还是今天
        (DateTime(2026, 12, 24, 23, 59), '23:59'),
        (DateTime(2026, 12, 23, 14, 32), '昨天 14:32'),
        (DateTime(2026, 12, 22, 14, 32), '星期二 14:32'),
        (DateTime(2026, 12, 20, 14, 32), '星期日 14:32'),
        (DateTime(2026, 12, 18, 14, 32), '星期五 14:32'),
        (DateTime(2026, 12, 17, 14, 32), '12月17日 14:32'),
        (DateTime(2026, 1, 2, 14, 32), '1月2日 14:32'),
        (DateTime(2025, 12, 20, 14, 32), '2025年12月20日 14:32'),
        (DateTime(2026, 12, 25, 0, 1), '12月25日 00:01'),
        (DateTime(2027, 1, 1, 8), '2027年1月1日 08:00'),
      ]) {
        expect(formatTimeLine(time, now), want, reason: '$time');
      }
    });

    test('零点前后一分钟', () {
      final before = DateTime(2026, 12, 23, 23, 59);
      final after = DateTime(2026, 12, 24, 0, 1);
      expect(formatTimeLine(before, before), '23:59');
      expect(formatTimeLine(before, after), '昨天 23:59');
      expect(formatTimeLine(after, after), '00:01');
    });

    test('跨年时，昨天和星期几照样写', () {
      final newYear = DateTime(2027, 1, 1, 10);
      expect(formatTimeLine(DateTime(2026, 12, 31, 9), newYear), '昨天 09:00');
      expect(formatTimeLine(DateTime(2026, 12, 29, 9), newYear), '星期二 09:00');
      expect(
        formatTimeLine(DateTime(2026, 12, 25, 9), newYear),
        '2026年12月25日 09:00',
      );
    });

    test('一年里的每一天都对，包括夏令时切换、只有 23 或 25 小时的那天', () {
      for (var day = 1; day <= 366; day++) {
        final today = DateTime(2026, 1, day, 0, 30);
        final yesterday = DateTime(2026, 1, day - 1, 23, 30);
        final weekAgo = DateTime(2026, 1, day - 7, 12);
        expect(formatTimeLine(yesterday, today), '昨天 23:30', reason: '$today');
        expect(calendarDaysBetween(weekAgo, today), 7, reason: '$today');
        expect(untilMidnight(today), greaterThan(Duration.zero));
        final midnight = today.add(untilMidnight(today));
        expect(calendarDaysBetween(today, midnight), 1, reason: '$today');
      }
    });
  });

  test('时间行：第一条、隔 5 分钟及以上、跨天才有', () {
    final time = DateTime(2026, 12, 24, 14, 32);
    expect(needsTimeLine(null, time), isTrue);
    expect(needsTimeLine(time, time), isFalse);
    expect(
      needsTimeLine(time, time.add(const Duration(minutes: 4, seconds: 59))),
      isFalse,
    );
    expect(needsTimeLine(time, time.add(const Duration(minutes: 5))), isTrue);
    expect(
      needsTimeLine(
        DateTime(2026, 12, 23, 23, 59, 30),
        DateTime(2026, 12, 24, 0, 0, 30),
      ),
      isTrue,
    );
  });

  group('界面', () {
    late _Messaging messaging;
    late DateTime clock;

    Future<void> pumpChat(
      WidgetTester tester,
      List<ChatMessage> messages, {
      Size size = const Size(1000, 700),
      double left = 0,
      bool disableAnimations = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      messaging = _Messaging(messages);
      addTearDown(messaging.changes.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: disableAnimations),
            child: child!,
          ),
          home: Row(
            children: [
              SizedBox(width: left),
              Expanded(
                child: ChatScreen(
                  contactName: _contact.name,
                  contact: _contact,
                  messaging: messaging,
                  files: _Files(),
                  drafts: ChatDrafts(),
                  now: () => clock,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder bubble(String id) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.byType(ChatBubble),
    );

    /// 悬停才看得见的那份准确时间的透明度。
    double opacity(WidgetTester tester, String id) => tester
        .widget<FadeTransition>(
          find.descendant(
            of: bubble(id),
            matching: find.byType(FadeTransition),
          ),
        )
        .opacity
        .value;

    Finder exact(String id) => find.descendant(
      of: find.descendant(
        of: bubble(id),
        matching: find.byType(AnimatedOpacity),
      ),
      matching: find.byType(Text),
    );

    /// 每条消息上面的时间行；没有就是 null。
    Map<String, String?> lines(WidgetTester tester) => {
      for (final message in messaging.list)
        message.id: tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(ValueKey(message.id)),
                matching: find.byType(Text),
              ),
            )
            .where((text) => text.textAlign == TextAlign.center)
            .firstOrNull
            ?.data,
    };

    Future<TestGesture> mouse(WidgetTester tester) async {
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      return gesture;
    }

    setUp(() => clock = now);

    testWidgets('各种消息一样算；中间一条删掉后重新算对', (tester) async {
      final start = DateTime(2026, 12, 24, 14);
      DateTime at(int minutes) => start.add(Duration(minutes: minutes));
      final messages = [
        _message('旧', DateTime(2026, 12, 23, 20)),
        _message('文字', at(0)),
        _message(
          '通话',
          at(4),
          call: const CallRecord(outgoing: true, outcome: CallOutcome.canceled),
        ),
        _message(
          '文件',
          at(8),
          file: FileOffer(
            fileId: FileOffer.newFileId(),
            name: '清单.txt',
            size: 10,
            keys: FileKeys.random(),
            hash: Uint8List(FileCipher.hashLength),
            via: FileTransferVia.r2,
          ),
        ),
        _message('焚', at(13), burn: true),
      ];
      await pumpChat(tester, messages);
      expect(lines(tester), {
        '旧': '昨天 20:00',
        '文字': '14:00',
        '通话': null,
        '文件': null,
        '焚': '14:13',
      });

      final kept = tester.state(bubble('文件'));
      messaging.list = [
        for (final message in messages)
          if (message.id != '通话') message,
      ];
      messaging.changes.add(_contact.sessionId);
      await tester.pumpAndSettle();
      expect(lines(tester), {
        '旧': '昨天 20:00',
        '文字': '14:00',
        '文件': '14:08',
        '焚': '14:13',
      });
      // 多了时间行，气泡还是原来那个
      expect(tester.state(bubble('文件')), same(kept));
    });

    testWidgets('时间行居中，上面 16、下面 8；最上面那条上面不留', (tester) async {
      await pumpChat(tester, [
        _message('一', DateTime(2026, 12, 24, 14)),
        _message('二', DateTime(2026, 12, 24, 14, 10)),
      ]);
      final first = tester.getRect(find.text('14:00').first);
      final second = tester.getRect(find.text('14:10').first);
      expect(first.center.dx, 500);
      expect(first.top, tester.getRect(find.byKey(const ValueKey('一'))).top);
      expect(second.top - tester.getRect(bubble('一')).bottom, 16);
      expect(tester.getRect(bubble('二')).top - second.bottom, 8);
    });

    testWidgets('悬停整行淡入准确时间，移开淡出；气泡不动、不重建', (tester) async {
      final time = DateTime(2026, 12, 24, 14, 32);
      await pumpChat(tester, [
        _message('收到的', time, burn: true),
        _message('自己发的', time, sent: true, burn: true),
      ]);
      final gesture = await mouse(tester);
      for (final (id, sent) in [('收到的', false), ('自己发的', true)]) {
        final text = find.widgetWithText(MessageText, id);
        final before = tester.getRect(text);
        final widget = tester.widget(text);
        expect(opacity(tester, id), 0);

        // 停在这一行空的地方，不在气泡上
        final row = tester.getRect(bubble(id));
        await gesture.moveTo(Offset(row.center.dx, row.center.dy));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(opacity(tester, id), 1);
        expect(tester.widget<Text>(exact(id)).data, '14:32');
        expect(tester.getRect(text), before);
        expect(tester.widget(text), same(widget));

        // 自己发的在标记和状态左边，收到的在标记右边；都靠气泡底边
        final clockRect = tester.getRect(exact(id));
        final mark = tester.getRect(
          find.descendant(
            of: bubble(id),
            matching: find.byIcon(Icons.local_fire_department_outlined),
          ),
        );
        if (sent) {
          expect(clockRect.right, lessThan(mark.left));
        } else {
          expect(clockRect.left, greaterThan(mark.right));
        }
        expect(clockRect.bottom, row.bottom);
        expect(mark.bottom, row.bottom);

        await gesture.moveTo(Offset.zero);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(opacity(tester, id), 0);
        expect(tester.getRect(text), before);
      }
    });

    testWidgets('系统关了动画：准确时间直接显示', (tester) async {
      await pumpChat(tester, [
        _message('一', DateTime(2026, 12, 24, 14, 32)),
      ], disableAnimations: true);
      final gesture = await mouse(tester);
      await gesture.moveTo(tester.getCenter(bubble('一')));
      await tester.pump();
      await tester.pump();
      expect(opacity(tester, '一'), 1);
    });

    testWidgets('读屏：每条都带时间，只有一份', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpChat(tester, [
        _message('一', DateTime(2026, 12, 24, 14, 32)),
        _message('二', DateTime(2026, 12, 24, 14, 33), sent: true),
      ]);
      final gesture = await mouse(tester);
      // 没悬停、悬停时都一样
      for (var i = 0; i < 2; i++) {
        // 14:32 还有一份是时间行
        expect(find.bySemanticsLabel(RegExp('14:32')), findsNWidgets(2));
        final label = tester
            .getSemantics(find.bySemanticsLabel(RegExp('14:33')))
            .label;
        expect('14:33'.allMatches(label), hasLength(1));
        await gesture.moveTo(tester.getCenter(bubble('二')));
        await tester.pumpAndSettle();
      }
      semantics.dispose();
    });

    testWidgets('过了零点自己变成“昨天”；日期没变不重画', (tester) async {
      clock = DateTime(2026, 12, 24, 23, 58, 30);
      await pumpChat(tester, [_message('一', DateTime(2026, 12, 24, 14, 32))]);
      expect(lines(tester), {'一': '14:32'});
      final before = tester.widget(bubble('一'));

      clock = DateTime(2026, 12, 24, 23, 59, 30);
      await tester.pump(const Duration(minutes: 1));
      expect(tester.widget(bubble('一')), same(before));

      // 离零点只有 30 秒，不用等满一分钟
      clock = DateTime(2026, 12, 25);
      await tester.pump(const Duration(seconds: 30));
      expect(lines(tester), {'一': '昨天 14:32'});
    });

    testWidgets('睡过零点：醒来一分钟内更新', (tester) async {
      await pumpChat(tester, [_message('一', DateTime(2026, 12, 24, 14, 32))]);
      clock = DateTime(2026, 12, 26, 8);
      await tester.pump(const Duration(minutes: 1));
      expect(lines(tester), {'一': '星期四 14:32'});
    });

    for (final (name, size, left) in [
      ('最窄 480', const Size(480, 600), 0.0),
      ('左右分栏', const Size(760, 600), 280.0),
    ]) {
      testWidgets('$name：长文字、状态、阅后即焚、时间放得下', (tester) async {
        final time = DateTime(2025, 12, 20, 14, 32);
        final file = FileOffer(
          fileId: FileOffer.newFileId(),
          name: '一个名字特别特别长长到一行放不下的装修预算最终版.xlsx',
          size: 48200,
          keys: FileKeys.random(),
          hash: Uint8List(FileCipher.hashLength),
          via: FileTransferVia.r2,
        );
        final long = '很长的一段话' * 20;
        await pumpChat(
          tester,
          [
            _message('a', time, text: long, burn: true),
            _message('b', time, text: long, sent: true, burn: true),
            _message('c', time, file: file, burn: true),
            _message('d', time, file: file, sent: true, burn: true),
          ],
          size: size,
          left: left,
        );
        expect(tester.takeException(), isNull);
        final gesture = await mouse(tester);
        for (final id in ['a', 'b', 'c', 'd']) {
          final row = tester.getRect(bubble(id));
          final clockRect = tester.getRect(exact(id));
          expect(clockRect.left, greaterThanOrEqualTo(row.left));
          expect(clockRect.right, lessThanOrEqualTo(row.right));
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: exact(id), matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse);

          // 占满宽度的气泡，悬停时也不变宽、不换行
          final body = find.descendant(
            of: bubble(id),
            matching: find.byType(Flexible),
          );
          final before = tester.getRect(body.first);
          await gesture.moveTo(row.center);
          await tester.pumpAndSettle();
          expect(opacity(tester, id), 1);
          expect(tester.getRect(body.first), before);
        }
      });
    }
  });
}
