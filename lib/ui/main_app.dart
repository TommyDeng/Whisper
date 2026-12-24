/// 耳语 Whisper - 主应用壳
///
/// 首页是联系人列表加聊天的分栏；通话从聊天里发起。
/// 通话条（[CallHost]）在窗口顶部，不挡住聊天输入和发文件；来电时不管停在哪一页都能看到。
/// 桌面端优先。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_theme.dart';
import 'call_overlay.dart';
import 'contacts_list.dart';

class WhisperApp extends StatelessWidget {
  const WhisperApp({super.key, required this.appearance});

  /// 跟随系统、浅色还是深色。
  final ValueListenable<ThemeMode> appearance;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: appearance,
      builder: (context, mode, _) => _app(mode),
    );
  }

  Widget _app(ThemeMode mode) {
    return MaterialApp(
      title: '耳语 Whisper',
      // 换深浅时直接换、不渐变。
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: mode,
      themeAnimationStyle: AnimationStyle.noAnimation,
      // 界面只有中文。系统控件自带的文字（右键菜单、关闭提示）也用中文。
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) =>
          CallHost(child: child ?? const SizedBox.shrink()),
      home: const ContactsListScreen(),
    );
  }
}
