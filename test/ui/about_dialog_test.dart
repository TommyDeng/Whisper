import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/ui/about.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';
import 'package:whisper/ui/contacts_list.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    required Future<void> Function() openLogFolder,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showAboutWhisperDialog(context, openLogFolder: openLogFolder),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('边栏上连点三次只开一个窗口；关掉之后还能再开', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ContactsListScreen(
          loadContacts: () async => [],
          loadUnread: () async => {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byTooltip('关于');
    for (var round = 0; round < 2; round++) {
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('关于耳语'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('关于耳语'), findsNothing);
    }
  });

  testWidgets('打开日志文件夹：连点三次只打开一次，立刻显示进行中', (tester) async {
    final gate = Completer<void>();
    var opened = 0;
    await open(
      tester,
      openLogFolder: () {
        opened++;
        return gate.future;
      },
    );
    final button = find.widgetWithText(TextButton, '打开日志文件夹');
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(
      find.descendant(of: button, matching: find.byType(BusySpinner)),
      findsOneWidget,
    );
    await tester.tap(button);
    await tester.pump();
    gate.complete();
    await tester.pump();
    await tester.pump(kBusyMinVisible);
    expect(opened, 1);
    expect(find.byType(BusySpinner), findsNothing);
  });

  testWidgets('打不开日志文件夹时有提示，提示显示在对话框上面', (tester) async {
    await open(tester, openLogFolder: () async => throw StateError('打不开'));
    await tester.tap(find.text('打开日志文件夹'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.byType(TermDialog),
          matching: find.byType(Scaffold),
        ),
        matching: find.text('无法打开日志文件夹。'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('点对话框外面或按 Esc 收起', (tester) async {
    Future<void> check(Future<void> Function() close) async {
      await open(tester, openLogFolder: () async {});
      await close();
      await tester.pumpAndSettle();
      expect(find.byType(TermDialog), findsNothing);
    }

    await check(() => tester.tapAt(const Offset(5, 5)));
    await check(() => tester.sendKeyEvent(LogicalKeyboardKey.escape));
  });
}
