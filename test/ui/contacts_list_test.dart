import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/contact/contact_model.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';
import 'package:whisper/ui/contacts_list.dart';

Contact _contact(String id, String name, {bool verified = false}) => Contact(
  deviceId: id,
  name: name,
  x25519PublicKeyBase64: 'q83vEjRWeJA=',
  ed25519PublicKeyBase64: 'sig-$id',
  safetyCode: '11111 22222',
  isVerified: verified,
  createdAt: 1,
  lastMessageTime: 1,
  sessionId: 'session-$id',
  peerRole: 'b',
);

/// 数自己被重画了几次的聊天区。
class _Chat extends StatelessWidget {
  const _Chat(this.contact, this.onBuild);

  final Contact contact;
  final VoidCallback onBuild;

  @override
  Widget build(BuildContext context) {
    onBuild();
    return Text('聊天：${contact.name}');
  }
}

void main() {
  late List<Contact> contacts;
  late StreamController<void> updates;
  late int loads;
  late int chatBuilds;
  late List<String> removed;
  Future<void> Function()? onRemove;
  Future<void> Function()? onClear;

  setUp(() {
    contacts = [_contact('a', '妈妈'), _contact('b', '老爸'), _contact('c', '小姨')];
    updates = StreamController.broadcast();
    loads = 0;
    chatBuilds = 0;
    removed = [];
    onRemove = null;
    onClear = null;
  });

  tearDown(() => updates.close());

  Future<void> pumpHome(
    WidgetTester tester, {
    Size size = const Size(1000, 720),
    Widget Function(Contact contact, VoidCallback? onBack)? chatBuilder,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ContactsListScreen(
          loadContacts: () async {
            loads++;
            return List.of(contacts);
          },
          loadUnread: () async => {},
          isOnline: (_) => true,
          updates: updates.stream,
          removeContact: (contact) async {
            removed.add(contact.name);
            await onRemove?.call();
            contacts.removeWhere((c) => c.deviceId == contact.deviceId);
          },
          saveVerified: (contact, verified) async {
            contacts = [
              for (final c in contacts)
                c.deviceId == contact.deviceId
                    ? c.copyWith(isVerified: verified)
                    : c,
            ];
          },
          clearAllData: () async => onClear?.call(),
          chatBuilder:
              chatBuilder ?? (contact, _) => _Chat(contact, () => chatBuilds++),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(String name) => find.widgetWithText(ContactItem, name);
  ContactItem item(WidgetTester tester, String name) =>
      tester.widget<ContactItem>(row(name));
  List<String> names(WidgetTester tester) => [
    for (final item in tester.widgetList<ContactItem>(find.byType(ContactItem)))
      item.contact.name,
  ];

  Future<void> confirmDelete(WidgetTester tester, String name) async {
    await tester.tap(row(name), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除联系人…'));
    await tester.pumpAndSettle();
    expect(find.text('删除 $name？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
  }

  group('刷新', () {
    testWidgets('100 毫秒内来很多次更新，只读一次，聊天区不重画', (tester) async {
      await pumpHome(tester);
      await tester.tap(row('妈妈'));
      await tester.pumpAndSettle();
      loads = 0;
      chatBuilds = 0;

      contacts = [contacts[1], contacts[0], contacts[2]];
      for (var i = 0; i < 9; i++) {
        updates.add(null);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(loads, 0);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(loads, 1);
      expect(names(tester), ['老爸', '妈妈', '小姨']);
      expect(chatBuilds, 0);

      updates.add(null);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(loads, 2);
      expect(chatBuilds, 0);
    });
  });

  group('键盘', () {
    testWidgets('上下键选人，回车打开', (tester) async {
      await pumpHome(tester);
      expect(item(tester, '妈妈').focused, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(item(tester, '妈妈').focused, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(item(tester, '老爸').focused, isTrue);
      expect(find.textContaining('聊天：'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('聊天：老爸'), findsOneWidget);
      expect(item(tester, '老爸').selected, isTrue);
    });

    for (final (name, size) in [
      ('分栏', const Size(1000, 720)),
      ('单栏', const Size(480, 560)),
    ]) {
      testWidgets('$name时点开聊天，输入框拿到焦点', (tester) async {
        final input = FocusNode();
        addTearDown(input.dispose);
        await pumpHome(
          tester,
          size: size,
          chatBuilder: (contact, _) =>
              Material(child: TextField(focusNode: input, autofocus: true)),
        );
        await tester.tap(row('老爸'));
        await tester.pumpAndSettle();
        expect(input.hasFocus, isTrue);
      });
    }

    testWidgets('单栏时从聊天返回，上下键马上能用', (tester) async {
      await pumpHome(
        tester,
        size: const Size(480, 560),
        chatBuilder: (contact, onBack) => Material(
          child: TextField(
            autofocus: true,
            decoration: InputDecoration(
              suffixIcon: TextButton(
                onPressed: onBack,
                child: const Text('返回'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(row('老爸'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(item(tester, '妈妈').focused, isTrue);
    });

    testWidgets('Tab 走到列表时看得见焦点；人多时跟着滚动', (tester) async {
      contacts = [for (var i = 0; i < 40; i++) _contact('$i', '联系人$i')];
      await pumpHome(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(item(tester, '联系人0').focused, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(item(tester, '联系人39').focused, isTrue);
      final list = tester.getRect(find.byType(ContactListView));
      expect(
        tester.getRect(row('联系人39')).bottom,
        lessThanOrEqualTo(list.bottom),
      );
    });

    for (final (name, open) in <(String, Future<void> Function(WidgetTester))>[
      ('菜单键', (tester) => tester.sendKeyEvent(LogicalKeyboardKey.contextMenu)),
      (
        'Shift+F10',
        (tester) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.f10);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        },
      ),
    ]) {
      testWidgets('$name 打开右键菜单，贴着那一行；方向键和回车能选，全程不用鼠标', (tester) async {
        await pumpHome(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await open(tester);
        await tester.pumpAndSettle();
        expect(find.text('查看安全码'), findsOneWidget);
        expect(find.text('删除联系人…'), findsOneWidget);
        final menu = tester.getRect(find.text('查看安全码'));
        final at = tester.getRect(row('老爸'));
        expect(menu.top, inInclusiveRange(at.center.dy, at.bottom + 24));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('安全码'), findsOneWidget);
        expect(find.textContaining('0xabcdef12'), findsOneWidget);

        // Esc 关掉安全码，焦点回到列表
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('安全码'), findsNothing);
        expect(item(tester, '老爸').focused, isTrue);

        await open(tester);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('删除 老爸？'), findsOneWidget);
        // 不能恢复的操作，直接按回车是取消
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('删除 老爸？'), findsNothing);
        expect(removed, isEmpty);
      });
    }
  });

  group('安全码', () {
    testWidgets('从右键菜单标成已验证，列表和正开着的聊天都跟着变', (tester) async {
      await pumpHome(tester);
      await tester.tap(row('妈妈'));
      await tester.pumpAndSettle();
      await tester.tap(row('妈妈'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看安全码'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('已核对一致'));
      await tester.pumpAndSettle();
      expect(item(tester, '妈妈').contact.isVerified, isTrue);
      expect(tester.widget<_Chat>(find.byType(_Chat)).contact.isVerified, true);
    });
  });

  group('删除联系人', () {
    testWidgets('确认后那一行立刻消失，还没删完也一样；期间来更新也不冒出来', (tester) async {
      final gate = Completer<void>();
      onRemove = () => gate.future;
      await pumpHome(tester);
      await tester.tap(row('老爸'));
      await tester.pumpAndSettle();
      await confirmDelete(tester, '老爸');
      await tester.pump();
      await tester.pump();
      expect(names(tester), ['妈妈', '小姨']);
      expect(removed, ['老爸']);
      updates.add(null);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(names(tester), ['妈妈', '小姨']);
      expect(find.text('选一个联系人开始聊天'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(names(tester), ['妈妈', '小姨']);
    });

    testWidgets('没删成：放回原位并提示', (tester) async {
      final gate = Completer<void>();
      onRemove = () async {
        await gate.future;
        throw StateError('没删成');
      };
      await pumpHome(tester);
      await confirmDelete(tester, '老爸');
      await tester.pumpAndSettle();
      expect(names(tester), ['妈妈', '小姨']);
      gate.complete();
      await tester.pumpAndSettle();
      expect(names(tester), ['妈妈', '老爸', '小姨']);
      expect(find.text('没能删除 老爸，请再试一次。'), findsOneWidget);
    });

    testWidgets('确认键连点三次只删一次，也不会退掉主界面', (tester) async {
      await pumpHome(tester);
      await confirmDelete(tester, '老爸');
      final button = find.widgetWithText(FilledButton, '删除');
      await tester.tap(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(removed, ['老爸']);
      expect(names(tester), ['妈妈', '小姨']);
    });
  });

  testWidgets('清除全部数据：显示进行中，期间关不掉也点不了别的，只清一次', (tester) async {
    final gate = Completer<void>();
    var clears = 0;
    onClear = () {
      clears++;
      return gate.future;
    };
    await pumpHome(tester);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除全部数据…'));
    await tester.pumpAndSettle();
    final confirm = find.byType(FilledButton);
    for (var i = 0; i < 3; i++) {
      await tester.tap(confirm);
      await tester.pump();
    }
    await tester.pump(kBusyDelay);
    expect(
      find.descendant(of: confirm, matching: find.byType(BusySpinner)),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tap(find.text('取消'), warnIfMissed: false);
    await tester.tap(find.byTooltip('关闭'), warnIfMissed: false);
    await tester.tapAt(const Offset(20, 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('清除全部数据？'), findsOneWidget);
    expect(find.textContaining('聊天：'), findsNothing);

    gate.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(clears, 1);
    expect(find.text('清除全部数据？'), findsNothing);
    expect(find.text('已清除全部数据'), findsOneWidget);
  });
}
