import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/ui/app_theme.dart';

/// 两种颜色的对比度，按 WCAG 的算法，1–21。
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  // 每种有用的文字颜色，和它会出现在上面的底色。
  const pairs = <String, (Color, List<Color>)>{
    '正文': (
      AppTheme.text,
      [
        AppTheme.bg,
        AppTheme.panel,
        AppTheme.field,
        AppTheme.raised,
        AppTheme.hover,
        AppTheme.accentSoft,
        AppTheme.border,
      ],
    ),
    '标题': (AppTheme.textBright, [AppTheme.bg, AppTheme.panel, AppTheme.raised]),
    '次要文字': (
      AppTheme.text2,
      [
        AppTheme.bg,
        AppTheme.panel,
        AppTheme.field,
        AppTheme.raised,
        AppTheme.hover,
        AppTheme.accentSoft,
        AppTheme.sentBg,
        AppTheme.alertSoft,
      ],
    ),
    '更淡的文字': (
      AppTheme.text3,
      [
        AppTheme.bg,
        AppTheme.panel,
        AppTheme.field,
        AppTheme.raised,
        AppTheme.hover,
      ],
    ),
    '自己的气泡': (AppTheme.sentText, [AppTheme.sentBg, AppTheme.accentSoft]),
    '链接': (AppTheme.accent, [AppTheme.panel, AppTheme.raised, AppTheme.sentBg]),
    '重点按钮': (AppTheme.onAccent, [AppTheme.accent]),
    '红底按钮和未读数': (AppTheme.onAlert, [AppTheme.alert]),
    '红字': (
      AppTheme.alertText,
      [
        AppTheme.bg,
        AppTheme.panel,
        AppTheme.raised,
        AppTheme.alertSoft,
        AppTheme.sentBg,
      ],
    ),
    '黄字': (
      AppTheme.amber,
      [AppTheme.bg, AppTheme.panel, AppTheme.raised, AppTheme.sentBg],
    ),
  };

  for (final MapEntry(key: name, value: (color, backgrounds))
      in pairs.entries) {
    test('$name在它的底色上对比度不低于 4.5:1', () {
      for (final background in backgrounds) {
        expect(
          contrast(color, background),
          greaterThanOrEqualTo(4.5),
          reason: '$name 在 $background 上',
        );
      }
    });
  }

  test('颜色只写在 app_theme.dart 里', () {
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.endsWith('app_theme.dart') &&
            file.readAsStringSync().contains('Color(0x'))
          file.path,
    ];
    expect(offenders, isEmpty);
  });
}
