import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    theme: AppTheme.dark,
    home: Scaffold(body: Center(child: child)),
  );

  Widget button(Future<void> Function() onRun, {bool system = false}) => host(
    BusyAction(
      onRun: onRun,
      system: system,
      builder: (context, onPressed, busy) => FilledButton(
        onPressed: onPressed,
        child: BusyLabel('保存', busy: busy),
      ),
    ),
  );

  testWidgets('连点三次只执行一次；超过 150 ms 才显示进行中；结束后可以再点', (tester) async {
    var calls = 0;
    var gate = Completer<void>();
    await tester.pumpWidget(
      button(() {
        calls++;
        return gate.future;
      }),
    );
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('保存'));
    }
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(BusySpinner), findsNothing);
    final width = tester.getSize(find.byType(FilledButton)).width;
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byType(BusySpinner), findsOneWidget);
    expect(tester.getSize(find.byType(FilledButton)).width, width);

    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(BusySpinner), findsNothing);
    gate = Completer<void>()..complete();
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('调系统接口之前，进行中已经画出来', (tester) async {
    bool? shown;
    await tester.pumpWidget(
      button(() async {
        shown = find.byType(BusySpinner).evaluate().isNotEmpty;
      }, system: true),
    );
    await tester.tap(find.text('保存'));
    expect(shown, isNull);
    await tester.pump();
    expect(shown, isTrue);
  });

  testWidgets('出错后可以再点', (tester) async {
    final busy = BusyController();
    addTearDown(busy.dispose);
    Object? error;
    unawaited(
      busy
          .run(() async => throw StateError('坏了'))
          .then<void>((_) {}, onError: (Object e) => error = e),
    );
    expect(busy.running, isTrue);
    await tester.pump();
    await tester.pump();
    expect(error, isStateError);
    expect(busy.running, isFalse);
  });

  testWidgets('执行途中按钮被移除不报错', (tester) async {
    final gate = Completer<void>();
    await tester.pumpWidget(button(() => gate.future));
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pumpWidget(host(const SizedBox()));
    gate.complete();
    await tester.pump(const Duration(seconds: 1));
  });
}
