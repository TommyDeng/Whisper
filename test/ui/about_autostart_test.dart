import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/autostart.dart';
import 'package:whisper/ui/about.dart';
import 'package:whisper/ui/app_theme.dart';
import 'package:whisper/ui/busy_action.dart';

class _FakeAutostart implements Autostart {
  _FakeAutostart({this.enabled = false, this.fail = false, this.gate});

  bool enabled;
  bool fail;

  /// 不为 null 时，设置要等它完成。
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<void> setEnabled(bool value) async {
    calls++;
    await gate?.future;
    if (fail) throw StateError('失败');
    enabled = value;
  }
}

Future<void> _pump(WidgetTester tester, Autostart autostart) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: AutostartSwitch(autostart: autostart)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('开关显示系统里的状态，点一下就改掉', (tester) async {
    final autostart = _FakeAutostart(enabled: false);
    await _pump(tester, autostart);
    expect(find.text('开机自动启动'), findsOneWidget);
    expect(tester.widget<TermSwitch>(find.byType(TermSwitch)).value, isFalse);

    await tester.tap(find.byType(TermSwitch));
    await tester.pumpAndSettle();
    expect(autostart.enabled, isTrue);
    expect(tester.widget<TermSwitch>(find.byType(TermSwitch)).value, isTrue);

    await tester.tap(find.byType(TermSwitch));
    await tester.pumpAndSettle();
    expect(autostart.enabled, isFalse);
    expect(tester.widget<TermSwitch>(find.byType(TermSwitch)).value, isFalse);
  });

  testWidgets('已经打开时开关是开的', (tester) async {
    await _pump(tester, _FakeAutostart(enabled: true));
    expect(tester.widget<TermSwitch>(find.byType(TermSwitch)).value, isTrue);
  });

  bool isOn(WidgetTester tester) =>
      tester.widget<TermSwitch>(find.byType(TermSwitch)).value;

  testWidgets('开关立刻拨过去；系统没设成再拨回来并提示', (tester) async {
    final autostart = _FakeAutostart(fail: true, gate: Completer());
    await _pump(tester, autostart);
    await tester.tap(find.byType(TermSwitch));
    await tester.pump();
    expect(isOn(tester), isTrue);
    expect(find.text('设置没有成功'), findsNothing);

    autostart.gate!.complete();
    await tester.pumpAndSettle();
    expect(isOn(tester), isFalse);
    expect(find.text('设置没有成功'), findsOneWidget);
  });

  testWidgets('系统说成功了、其实没改：也拨回来并提示', (tester) async {
    final autostart = _IgnoringAutostart();
    await _pump(tester, autostart);
    await tester.tap(find.byType(TermSwitch));
    await tester.pumpAndSettle();
    expect(isOn(tester), isFalse);
    expect(find.text('设置没有成功'), findsOneWidget);
  });

  testWidgets('连点三次只设置一次，等久了转圈', (tester) async {
    final autostart = _FakeAutostart(gate: Completer());
    await _pump(tester, autostart);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byType(TermSwitch));
      await tester.pump();
    }
    expect(isOn(tester), isTrue);
    await tester.pump(kBusyDelay);
    expect(find.byType(BusySpinner), findsOneWidget);
    autostart.gate!.complete();
    await tester.pumpAndSettle();
    expect(autostart.calls, 1);
    expect(isOn(tester), isTrue);
    expect(find.byType(BusySpinner), findsNothing);
  });

  testWidgets('键盘也能拨：Tab 走到，空格切换', (tester) async {
    final autostart = _FakeAutostart();
    await _pump(tester, autostart);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(autostart.enabled, isTrue);
  });
}

class _IgnoringAutostart implements Autostart {
  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<void> setEnabled(bool enabled) async {}
}
