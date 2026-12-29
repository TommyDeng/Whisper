import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' hide MessageCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whisper/contact/contact.dart';
import 'package:whisper/files/file_direct_service.dart';
import 'package:whisper/files/file_relay_api.dart';
import 'package:whisper/files/file_relay_transfer.dart';
import 'package:whisper/files/file_share_service.dart';
import 'package:whisper/identity/identity_store.dart';
import 'package:whisper/messaging/message_codec.dart';
import 'package:whisper/messaging/messaging_service.dart';
import 'package:whisper/storage/storage.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';
import 'package:whisper/ui/chat_composer.dart';
import 'package:whisper/ui/chat_draft.dart';
import 'package:whisper/ui/chat_screen.dart';
import 'package:whisper/ui/chat_text.dart';
import 'package:whisper/ui/clipboard_image.dart';
import 'package:whisper/ui/file_drop.dart';
import 'package:whisper/ui/file_transfer_ui.dart';

import '../files/fake_file_link.dart';
import '../files/fake_file_relay.dart';
import '../relay/fake_relay.dart';

void main() {
  late IdentityKeyPair alice;
  late Contact bob;
  late Contact carol;
  late FakeRelay relay;
  late _FlakyMessaging messaging;
  late FakeFileRelay fileRelay;
  late FileShareService files;
  late ChatDrafts drafts;
  late _FakePaste paste;
  late _FakePicker picker;
  late Directory dir;
  Future<void> Function(String path)? reveal;
  Future<bool> Function(String path)? exists;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Contact> contact(String id) async {
    final keys = await generateIdentityKeyPair();
    final contact = Contact(
      deviceId: id,
      name: id,
      x25519PublicKeyBase64: keys.x25519PublicKeyBase64,
      ed25519PublicKeyBase64: keys.ed25519PublicKeyBase64,
      safetyCode: 'code',
      isVerified: false,
      createdAt: 1,
      lastMessageTime: 0,
      sessionId: 'session-$id-00000000000000000001',
      peerRole: 'a',
    );
    await ContactStore.upsertContact(contact);
    return contact;
  }

  setUp(() async {
    AppDatabase.useForTesting(
      await AppDatabase.openAt(inMemoryDatabasePath, singleInstance: false),
    );
    alice = await generateIdentityKeyPair();
    bob = await contact('Bob');
    carol = await contact('Carol');
    relay = FakeRelay();
    messaging = _FlakyMessaging(
      baseUri: Uri.parse('ws://relay.test'),
      connector: relay.connect,
      identity: () async => alice,
    );
    await messaging.start();
    while (relay.connections.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    for (final connection in relay.connections) {
      connection.push({'type': 'welcome', 'peer': 'a', 'peerOnline': false});
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    fileRelay = FakeFileRelay();
    files = FileShareService(
      messaging: messaging,
      transfer: FileRelayTransfer(fileRelay, retryDelay: Duration.zero),
    );
    drafts = ChatDrafts();
    paste = _FakePaste();
    picker = _FakePicker();
    reveal = null;
    exists = null;
    dir = await Directory.systemTemp.createTemp('whisper_send_');
  });

  tearDown(() async {
    await files.dispose();
    await messaging.dispose();
    await AppDatabase.close();
    await dir.delete(recursive: true);
  });

  String source(String name) => (File(
    '${dir.path}${Platform.pathSeparator}$name',
  )..writeAsBytesSync(List.filled(10, 1))).path;

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    required String what,
  }) async {
    for (var i = 0; i < 250; i++) {
      if (condition()) return;
      await tester.pump(const Duration(milliseconds: 10));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    fail('等待超时：$what');
  }

  Future<void> pumpChat(WidgetTester tester, Contact who) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ChatScreen(
          key: ValueKey(who.deviceId),
          contactName: who.name,
          contact: who,
          messaging: messaging,
          files: files,
          filePicker: picker,
          drafts: drafts,
          pasteSource: paste,
          revealFile: reveal,
          fileExists: exists,
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      what: '聊天界面加载完',
    );
  }

  /// 等界面发起的读库都做完。
  ///
  /// 前一次还没读完时，后一次会排队等锁，sqflite 为此开一个 10 秒的警告计时器。
  /// 测试在这时结束，就会因为“还有计时器”失败。锁先到先得，排在最后的这次读完了，
  /// 前面的也都读完了。
  Future<void> databaseIdle(WidgetTester tester) async {
    var done = false;
    unawaited(
      LocalDatabase.getFilePaths(bob.sessionId).then((_) => done = true),
    );
    await pumpUntil(tester, () => done, what: '读库做完');
  }

  String typed(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<List<ChatMessage>> sent(WidgetTester tester, Contact who) async {
    // 气泡比存库先出现；存到一半就进 runAsync 会和那次写入互相等
    await pumpUntil(
      tester,
      () => messaging.unsavedMessages(who.sessionId).isEmpty,
      what: '存好',
    );
    return (await tester.runAsync(() => messaging.messages(who)))!;
  }

  Future<void> drop(WidgetTester tester, List<String> paths) async {
    final before = tester.widgetList(find.byIcon(Icons.close)).length;
    tester.widget<FileDropTarget>(find.byType(FileDropTarget)).onFiles(paths);
    await pumpUntil(
      tester,
      () => tester.widgetList(find.byIcon(Icons.close)).length > before,
      what: '附件栏',
    );
  }

  Future<void> confirmRelay(WidgetTester tester) async {
    await pumpUntil(
      tester,
      () => find.text(kRelayConfirmTitle).evaluate().isNotEmpty,
      what: '中转确认',
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(kRelayConfirmSend));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('输入框', () {
    testWidgets('粘贴三行：Ctrl+V、Shift+Insert、右键都一样，发出去也是三行', (tester) async {
      paste.string = '第一行\r\n第二行\r\n第三行';
      const lines = '第一行\n第二行\n第三行';
      await pumpChat(tester, bob);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(typed(tester), lines);

      await tester.enterText(find.byType(TextField), '');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.insert);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(typed(tester), lines);

      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.byType(TextField), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      for (final label in [
        kCutLabel,
        kCopyLabel,
        kPasteLabel,
        kSelectAllLabel,
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text(kPasteLabel));
      await tester.pumpAndSettle();
      expect(typed(tester), lines);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(typed(tester), isEmpty);
      await pumpUntil(
        tester,
        () => find.byType(ChatBubble).evaluate().isNotEmpty,
        what: '气泡',
      );
      expect((await sent(tester, bob)).single.text, lines);
    });

    testWidgets('粘贴插在光标处，替换选中的字', (tester) async {
      paste.string = 'X';
      await pumpChat(tester, bob);
      await tester.enterText(find.byType(TextField), 'abcd');
      drafts.of('Bob').text.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(typed(tester), 'aXd');
      expect(drafts.of('Bob').text.selection.baseOffset, 2);
    });

    testWidgets('Shift+回车、Ctrl+回车换行；组字时回车不发送', (tester) async {
      await pumpChat(tester, bob);
      await tester.enterText(find.byType(TextField), 'a');
      for (final modifier in [
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.controlLeft,
      ]) {
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pump();
      expect(typed(tester), 'a\n\n');

      drafts.of('Bob').text.value = const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(typed(tester), 'nihao');
      expect(await sent(tester, bob), isEmpty);
    });

    testWidgets('从一行长到八行，再多在框内滚动；发送按钮贴着底边', (tester) async {
      await pumpChat(tester, bob);
      double height() => tester.getSize(find.byType(TextField)).height;
      final one = height();
      await tester.enterText(find.byType(TextField), 'a\nb\nc');
      await tester.pump();
      final three = height();
      expect(three, greaterThan(one * 2));
      final field = tester.getRect(find.byType(TextField));
      expect(
        tester.getRect(find.byTooltip('发送')).bottom,
        closeTo(field.bottom, 6),
      );
      await tester.enterText(find.byType(TextField), 'a\n' * 7);
      await tester.pump();
      final eight = height();
      await tester.enterText(find.byType(TextField), 'a\n' * 30);
      await tester.pump();
      expect(height(), eight);
      expect(eight, greaterThan(three));
    });

    testWidgets('超过 16 KB 提示分条发，文字和附件都留着', (tester) async {
      await pumpChat(tester, bob);
      await drop(tester, [source('a.txt')]);
      final long = '字' * (MessageCodec.maxTextBytes ~/ 3 + 1);
      await tester.enterText(find.byType(TextField), long);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.textContaining('请分几条发'), findsOneWidget);
      expect(typed(tester), long);
      expect(drafts.of('Bob').attachments, hasLength(1));
    });

    testWidgets('发送失败：原文放回，不盖掉新打的字', (tester) async {
      final gate = messaging.failNext = Completer<void>();
      await pumpChat(tester, bob);
      await tester.enterText(find.byType(TextField), '旧的');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(typed(tester), isEmpty);
      await tester.enterText(find.byType(TextField), '新的');
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(typed(tester), '旧的\n新的');
      expect(find.text('发送失败，请稍后再试。'), findsOneWidget);
    });
  });

  group('气泡下一帧出现', () {
    testWidgets('按下回车，下一帧就有气泡；存好后还是同一个，不重复，不跳位置', (tester) async {
      await tester.runAsync(() => messaging.sendText(bob, '以前的'));
      await pumpChat(tester, bob);
      await pumpUntil(
        tester,
        () => find.text('以前的').evaluate().isNotEmpty,
        what: '旧消息',
      );

      final bubble = find.widgetWithText(ChatBubble, '新的');
      await tester.enterText(find.byType(TextField), '新的');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      // 只画一帧，不让查库、存库往前走
      await tester.pump();
      expect(bubble, findsOneWidget);
      expect(tester.widget<ChatBubble>(bubble).status, OutgoingStatus.sending);
      final element = tester.element(bubble);
      final place = tester.getRect(bubble);

      var steps = 0;
      await pumpUntil(tester, () {
        // 存的过程中每一帧都在，而且只有一个
        expect(bubble, findsOneWidget);
        expect(tester.element(bubble), same(element));
        expect(tester.getRect(bubble), place);
        return messaging.unsavedMessages(bob.sessionId).isEmpty &&
            ++steps > 10;
      }, what: '存好');
      expect((await sent(tester, bob)).map((m) => m.text), ['以前的', '新的']);
    });

    testWidgets('连着发几条，查库慢也不会先消失再出现', (tester) async {
      await pumpChat(tester, bob);
      for (final text in ['一', '二', '三']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
      }
      var steps = 0;
      await pumpUntil(tester, () {
        for (final text in ['一', '二', '三']) {
          expect(find.widgetWithText(ChatBubble, text), findsOneWidget);
        }
        return messaging.unsavedMessages(bob.sessionId).isEmpty &&
            ++steps > 10;
      }, what: '都存好');
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('一'), lessThan(top('二')));
      expect(top('二'), lessThan(top('三')));
    });

    testWidgets('消息还没读出来就发：气泡也在下一帧出现', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: ChatScreen(
            contactName: bob.name,
            contact: bob,
            messaging: messaging,
            files: files,
            drafts: drafts,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '急事');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.widgetWithText(ChatBubble, '急事'), findsOneWidget);
      var steps = 0;
      await pumpUntil(tester, () {
        expect(find.widgetWithText(ChatBubble, '急事'), findsOneWidget);
        return messaging.unsavedMessages(bob.sessionId).isEmpty &&
            ++steps > 10;
      }, what: '存好');
    });
  });

  group('本地文件检查', () {
    testWidgets('一直不返回：消息照样显示，新消息也能显示；晚到的结果只改那张卡片', (tester) async {
      final slow = source('慢.txt');
      final gone = source('没了.txt');
      await tester.runAsync(() async {
        await files.sendViaRelay(bob, File(slow));
        await files.sendViaRelay(bob, File(gone));
        await messaging.sendText(bob, '旧消息');
      });
      final gates = {slow: Completer<bool>(), gone: Completer<bool>()};
      var checks = 0;
      exists = (path) {
        checks++;
        return gates[path]!.future;
      };

      await pumpChat(tester, bob);
      expect(find.text('旧消息'), findsOneWidget);
      // 没查完先当作在
      expect(find.text('打开所在位置'), findsNWidgets(2));

      await tester.runAsync(() => messaging.sendText(bob, '新消息'));
      await pumpUntil(
        tester,
        () => find.text('新消息').evaluate().isNotEmpty,
        what: '新消息',
      );
      // 关掉再打开，不重复去查还没返回的
      await pumpChat(tester, carol);
      await pumpChat(tester, bob);
      expect(checks, 2);

      final text = tester.widget(find.widgetWithText(ChatBubble, '新消息'));
      gates[gone]!.complete(false);
      await tester.pump();
      await tester.pump();
      expect(find.text(kSourceFileMissing), findsOneWidget);
      expect(find.text('打开所在位置'), findsOneWidget);
      expect(tester.widget(find.widgetWithText(ChatBubble, '新消息')), same(text));
      gates[slow]!.complete(true);
      await tester.pump();
      expect(find.text('打开所在位置'), findsOneWidget);
    });

    testWidgets('很快查完：第一次画出来就是“已不在”，不闪', (tester) async {
      final gone = source('没了.txt');
      await tester.runAsync(() => files.sendViaRelay(bob, File(gone)));
      exists = (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return false;
      };
      await pumpChat(tester, bob); // 停在消息刚画出来那一帧
      expect(find.text(kSourceFileMissing), findsOneWidget);
      expect(find.text('打开所在位置'), findsNothing);
    });
  });

  group('附件', () {
    testWidgets('拖入三个，去掉一个再回车：只发两个，文字也发出，只问一次', (tester) async {
      await pumpChat(tester, bob);
      await drop(tester, [source('1.txt'), source('2.txt'), source('3.txt')]);
      expect(drafts.of('Bob').attachments, hasLength(3));
      await tester.tap(find.byTooltip('去掉 2.txt'));
      await tester.pump();
      expect(drafts.of('Bob').attachments, hasLength(2));

      await tester.enterText(find.byType(TextField), '看一下');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.textContaining('2 个文件'), findsOneWidget);
      await confirmRelay(tester);
      expect(drafts.of('Bob').attachments, isEmpty);
      await pumpUntil(
        tester,
        () => find.byType(ChatBubble).evaluate().length == 3,
        what: '两个文件一条文字',
      );
      final messages = await sent(tester, bob);
      expect(
        {for (final m in messages) m.file?.name ?? m.text},
        {'看一下', '1.txt', '3.txt'},
      );
      expect(find.text(kRelayConfirmTitle), findsNothing);
      expect(File('${dir.path}/2.txt').existsSync(), isTrue);
    });

    testWidgets('取消中转确认：附件还在', (tester) async {
      await pumpChat(tester, bob);
      await drop(tester, [source('1.txt')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(drafts.of('Bob').attachments, hasLength(1));
      expect(await sent(tester, bob), isEmpty);
    });

    testWidgets('文件夹、读不到的和超过 20 个的不收，给提示', (tester) async {
      await pumpChat(tester, bob);
      await drop(tester, [
        dir.path,
        '${dir.path}/没有',
        for (var i = 0; i < 22; i++) source('$i.txt'),
      ]);
      expect(drafts.of('Bob').attachments, hasLength(kMaxAttachments));
      expect(find.textContaining('不能发送文件夹'), findsOneWidget);
      expect(find.textContaining('有 2 个没加进来'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回形针可以一次选多个；连点三次只弹一次', (tester) async {
      picker.sources = [source('a.txt'), source('b.txt')];
      final gate = picker.gate = Completer<void>();
      await pumpChat(tester, bob);
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('发送文件'));
        await tester.pump();
      }
      expect(picker.calls, 1);
      gate.complete();
      await pumpUntil(
        tester,
        () => drafts.of('Bob').attachments.length == 2,
        what: '选好的文件',
      );
    });

    testWidgets('粘贴复制的文件进附件栏', (tester) async {
      paste.paths = [source('a.txt')];
      paste.string = 'a.txt';
      await pumpChat(tester, bob);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await pumpUntil(
        tester,
        () => find.byType(AttachmentTray).evaluate().isNotEmpty,
        what: '附件栏',
      );
      expect(typed(tester), isEmpty);
    });

    testWidgets('粘贴大截图要等：回形针转圈，读完就停', (tester) async {
      final gate = paste.imageGate = Completer<void>();
      await pumpChat(tester, bob);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(BusySpinner), findsOneWidget);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byType(BusySpinner), findsNothing);
    });

    testWidgets('阅后即焚：拖和粘贴文件都不收', (tester) async {
      await pumpChat(tester, bob.copyWith(burnAfterRead: true));
      tester.widget<FileDropTarget>(find.byType(FileDropTarget)).onFiles([
        source('a.txt'),
      ]);
      await tester.pump();
      expect(find.text('阅后即焚开着时不能发文件。'), findsOneWidget);
      expect(drafts.of('Bob').attachments, isEmpty);
    });

    testWidgets('拖着文件经过时提示松手添加', (tester) async {
      await pumpChat(tester, bob);
      final target = tester.widget<FileDropTarget>(find.byType(FileDropTarget));
      target.onHover(true);
      await tester.pump();
      expect(find.text('松手添加'), findsOneWidget);
      target.onHover(false);
      await tester.pump();
      expect(find.text('松手添加'), findsNothing);
    });

    testWidgets('草稿各归各的，切回来还在', (tester) async {
      await pumpChat(tester, bob);
      await tester.enterText(find.byType(TextField), '给 Bob 的');
      await drop(tester, [source('a.txt')]);

      await pumpChat(tester, carol);
      expect(typed(tester), isEmpty);
      expect(find.byType(AttachmentTray), findsNothing);
      await tester.enterText(find.byType(TextField), '给 Carol 的');

      await pumpChat(tester, bob);
      expect(typed(tester), '给 Bob 的');
      expect(find.text('a.txt'), findsOneWidget);
    });

    testWidgets('粘贴还没读完就切走：东西仍然进原来那个人的草稿', (tester) async {
      paste.string = '晚到的';
      final gate = paste.gate = Completer<void>();
      await pumpChat(tester, bob);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await pumpChat(tester, carol);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(typed(tester), isEmpty);
      expect(drafts.of('Bob').text.text, '晚到的');
    });
  });

  group('队列', () {
    testWidgets('一个失败，后面的照常发；切走联系人照常走完', (tester) async {
      final gate = Completer<void>();
      var puts = 0;
      fileRelay.before = (op, index) async {
        if (op != 'put') return;
        if (puts++ == 0) {
          await gate.future;
          throw const FileRelayException(400, 'nope');
        }
      };
      await pumpChat(tester, bob);
      await drop(tester, [source('1.txt'), source('2.txt'), source('3.txt')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await confirmRelay(tester);
      await pumpUntil(
        tester,
        () => find.textContaining('排队中').evaluate().length == 2,
        what: '两个在排队',
      );
      expect(find.textContaining('正在发送 1.txt'), findsOneWidget);

      await pumpChat(tester, carol);
      gate.complete();
      var done = <ChatMessage>[];
      for (
        var i = 0;
        i < 200 && (done.length < 2 || files.uploads(bob.sessionId).length > 1);
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
        done = await sent(tester, bob);
      }
      expect([for (final m in done) m.file!.name], ['2.txt', '3.txt']);
      expect(files.uploads(bob.sessionId).single.name, '1.txt');
      expect(files.uploads(bob.sessionId).single.failed, isTrue);
    });

    testWidgets('直传走不通：一批只问一次；不同意就放回附件栏', (tester) async {
      await tester.runAsync(() async {
        for (final connection in relay.connections) {
          connection.push({'type': 'peer-online'});
        }
        await files.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      files = FileShareService(
        messaging: messaging,
        transfer: FileRelayTransfer(fileRelay, retryDelay: Duration.zero),
        direct: FileDirectService(
          transport: _DeadTransport(),
          createLink: () => FakeLinkPair().alice,
        ),
      );
      expect(messaging.peerOnline(bob.sessionId), isTrue);
      await pumpChat(tester, bob);
      await drop(tester, [source('1.txt'), source('2.txt')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await pumpUntil(
        tester,
        () => find.text(kRelayConfirmTitle).evaluate().isNotEmpty,
        what: '中转确认',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('2 个文件'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text(kRelayConfirmTitle), findsNothing);
      expect(
        [for (final item in drafts.of('Bob').attachments) item.name],
        ['1.txt', '2.txt'],
      );
      expect(files.uploads(bob.sessionId), isEmpty);
      expect(files.queue.waiting(bob.sessionId), isEmpty);
      await databaseIdle(tester);
    });

    testWidgets('打开所在位置、安全码：连点三次只执行一次', (tester) async {
      final gate = Completer<void>();
      var reveals = 0;
      reveal = (_) {
        reveals++;
        return gate.future;
      };
      await pumpChat(tester, bob);
      await tester.runAsync(
        () => files.sendViaRelay(bob, File(source('a.txt'))),
      );
      await pumpUntil(
        tester,
        () => find.text('打开所在位置').evaluate().isNotEmpty,
        what: '文件气泡',
      );
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.widgetWithText(TextButton, '打开所在位置'));
        await tester.pump();
      }
      expect(reveals, 1);
      gate.complete();
      await tester.pumpAndSettle();

      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('查看安全码'), warnIfMissed: false);
      }
      await tester.pumpAndSettle();
      expect(find.text('安全码'), findsOneWidget);
    });

    testWidgets('排队中的可以取消', (tester) async {
      final gate = Completer<void>();
      fileRelay.before = (op, index) async {
        if (op == 'put') await gate.future;
      };
      await pumpChat(tester, bob);
      await drop(tester, [source('1.txt'), source('2.txt')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await confirmRelay(tester);
      final tile = find.widgetWithText(FileQueuedTile, '排队中 · 2.txt');
      await pumpUntil(tester, () => tile.evaluate().isNotEmpty, what: '排队');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.descendant(of: tile, matching: find.byType(TextButton)),
      );
      await tester.pump();
      await tester.pump();
      expect(tile, findsNothing);
      gate.complete();
      await pumpUntil(
        tester,
        () => find.byType(FileMessageBody).evaluate().isNotEmpty,
        what: '第一个发完',
      );
      expect((await sent(tester, bob)).single.file!.name, '1.txt');
    });
  });
}

class _FlakyMessaging extends MessagingService {
  _FlakyMessaging({
    required super.baseUri,
    required super.connector,
    required super.identity,
  });

  /// 不为 null 时，下一次发文字等它完成，然后失败。
  Completer<void>? failNext;

  @override
  Future<void> sendText(
    Contact contact,
    String text, {
    bool burn = false,
  }) async {
    final gate = failNext;
    if (gate != null) {
      failNext = null;
      await gate.future;
      throw StateError('没发出去');
    }
    await super.sendText(contact, text, burn: burn);
  }
}

/// 对方看着在线，信令却送不出去。
class _DeadTransport implements FileDirectTransport {
  @override
  Future<String?> send(Contact contact, String body) async => null;

  @override
  Stream<IncomingFileSignal> get incoming => const Stream.empty();

  @override
  Stream<({String sessionId, String id})> get dropped => const Stream.empty();
}

class _FakePaste extends PasteSource {
  List<String> paths = [];
  String? string;
  Completer<void>? gate;
  Completer<void>? imageGate;

  @override
  Future<List<String>> files() async {
    await gate?.future;
    return paths;
  }

  @override
  Future<String?> text() async => string;

  @override
  Future<ClipboardImageBytes?> image() async {
    await imageGate?.future;
    return null;
  }
}

class _FakePicker implements FileLocationPicker {
  List<String> sources = [];
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<List<String>> pickSources() async {
    calls++;
    await gate?.future;
    return sources;
  }

  @override
  Future<String?> pickSavePath({required String suggestedName}) async => null;
}
