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

const _hovered = {WidgetState.hovered};
const _pressed = {WidgetState.hovered, WidgetState.pressed};

/// 每种有用的文字颜色，和它会出现在上面的底色。
Map<String, (Color, List<Color>)> textPairs(AppColors c) {
  Color over(Color layer, Color base) => Color.alphaBlend(layer, base);
  List<Color> filled(Color color) => [
    color,
    solidTint(color, _hovered),
    solidTint(color, _pressed),
  ];
  final sentButton = [c.sentBg, over(c.hoverTint, c.sentBg)];
  return {
    '正文': (
      c.text,
      [
        c.bg,
        c.panel,
        c.field,
        c.raised,
        c.popup,
        c.hover,
        c.accentSoft,
        c.alertSoft,
        c.border,
        // 浮层、横幅、次要按钮、附件的 × 悬停和按下时
        for (final base in [
          c.bg,
          c.panel,
          c.raised,
          c.popup,
          c.accentSoft,
          c.border,
        ]) ...[over(c.hoverTint, base), over(c.pressTint, base)],
        over(c.selection, c.bg),
        over(c.selection, c.raised),
      ],
    ),
    '标题': (c.textBright, [c.bg, c.panel, c.raised, c.accentSoft]),
    '次要文字': (
      c.text2,
      [
        c.bg,
        c.panel,
        c.field,
        c.raised,
        c.popup,
        c.hover,
        c.accentSoft,
        c.alertSoft,
        c.avatar,
      ],
    ),
    '更淡的文字': (c.text3, [c.bg, c.panel, c.field, c.raised, c.hover]),
    '链接': (c.link, [c.bg, c.panel, c.raised]),
    '自己气泡里的正文': (
      c.sentText,
      [
        ...sentButton,
        over(c.pressTint, c.sentBg),
        over(c.sentTile, c.sentBg),
        over(c.sentSelection, c.sentBg),
      ],
    ),
    '自己气泡里的小字': (c.sentText2, sentButton),
    '主按钮': (c.onAccent, filled(c.accent)),
    '红底按钮和未读数': (c.onAlert, filled(c.alert)),
    '红字': (c.alertText, [c.bg, c.panel, c.raised, c.popup, c.alertSoft]),
    '黄字': (c.amber, [c.bg, c.panel, c.field, c.raised, c.accentSoft]),
  };
}

/// 圆点和线，只要看得出来。
Map<String, (Color, List<Color>)> shapePairs(AppColors c) => {
  '在线圆点': (c.online, [c.panel, c.accentSoft, c.hover]),
  '焦点框和进度条': (c.link, [c.bg, c.panel, c.raised]),
  '聊天输入框聚焦时的描边': (c.focusLine, [c.bg]),
};

void main() {
  for (final (mode, colors) in [
    ('深色', AppColors.dark),
    ('浅色', AppColors.light),
  ]) {
    void check(Map<String, (Color, List<Color>)> pairs, double least) {
      for (final MapEntry(key: name, value: (color, backgrounds))
          in pairs.entries) {
        test('$mode：$name在它的底色上对比度不低于 $least:1', () {
          for (final background in backgrounds) {
            expect(
              contrast(color, background),
              greaterThanOrEqualTo(least),
              reason: '$name 在 $background 上',
            );
          }
        });
      }
    }

    check(textPairs(colors), 4.5);
    check(shapePairs(colors), 3);
  }

  test('主题：两套颜色各自对得上', () {
    for (final (theme, colors) in [
      (AppTheme.dark, AppColors.dark),
      (AppTheme.light, AppColors.light),
    ]) {
      expect(theme.brightness, colors.brightness);
      expect(theme.extension<AppColors>(), same(colors));
      expect(theme.colorScheme.primary, colors.accent);
      expect(theme.colorScheme.error, colors.alertText);
      expect(theme.scaffoldBackgroundColor, colors.bg);
    }
    expect(AppColors.dark.accent, const Color(0xFF2D6FE0));
    expect(AppColors.light.accent, const Color(0xFF1F68DB));
  });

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
