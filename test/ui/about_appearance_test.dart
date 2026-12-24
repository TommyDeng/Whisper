import 'dart:io';
import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/desktop/appearance.dart';
import 'package:whisper/ui/about.dart';
import 'package:whisper/ui/app_theme.dart';

void main() {
  /// 和应用一样：外观一换，MaterialApp 就换主题。
  Future<Appearance> open(WidgetTester tester) async {
    final appearance = Appearance(
      file: () async => throw const FileSystemException('存不下'),
      titleBar: (_) async {},
    );
    addTearDown(appearance.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder(
        valueListenable: appearance,
        builder: (context, mode, _) => MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          themeAnimationStyle: AnimationStyle.noAnimation,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showAboutWhisperDialog(context, appearance: appearance),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    return appearance;
  }

  /// 三个选项里，读屏听到“已选中”的那些。
  List<String> checked(WidgetTester tester) => [
    for (final label in ['跟随系统', '浅色', '深色'])
      if (tester.getSemantics(find.text(label)).flagsCollection.isChecked ==
          CheckedState.isTrue)
        label,
  ];

  testWidgets('点了马上换，对话框不关；存不下时有提示', (tester) async {
    final appearance = await open(tester);
    expect(checked(tester), ['深色'], reason: '没选过就是深色');
    Color title() => tester.element(find.text('关于耳语')).colors.bg;
    expect(title(), AppColors.dark.bg);

    await tester.tap(find.text('浅色'));
    await tester.pump();
    expect(appearance.value, ThemeMode.light);
    expect(title(), AppColors.light.bg);
    expect(checked(tester), ['浅色']);
    await tester.pump();
    expect(find.text('没能保存，重启后会变回原来的外观'), findsWidgets);

    await tester.tap(find.text('深色'));
    await tester.pump();
    expect(appearance.value, ThemeMode.dark);
    expect(title(), AppColors.dark.bg);
    expect(find.byType(TermDialog), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('键盘：整行一个 Tab 位，左右键换，到头不绕', (tester) async {
    final appearance = await open(tester);
    final picker = find.byType(AppearancePicker);
    bool inside() {
      final focused = FocusManager.instance.primaryFocus!.context!;
      return find
          .descendant(
            of: picker,
            matching: find.byElementPredicate((e) => e == focused),
          )
          .evaluate()
          .isNotEmpty;
    }

    var stops = 0;
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      if (inside()) stops++;
    }
    expect(stops, greaterThan(0));
    while (!inside()) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(inside(), isFalse, reason: '再按一次 Tab 就离开这一行');
    while (!inside()) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }

    for (final (key, mode) in [
      (LogicalKeyboardKey.arrowRight, ThemeMode.dark),
      (LogicalKeyboardKey.arrowLeft, ThemeMode.light),
      (LogicalKeyboardKey.arrowLeft, ThemeMode.system),
      (LogicalKeyboardKey.arrowLeft, ThemeMode.system),
      (LogicalKeyboardKey.arrowRight, ThemeMode.light),
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(appearance.value, mode);
      expect(inside(), isTrue);
    }
    await tester.pumpAndSettle();
  });
}
