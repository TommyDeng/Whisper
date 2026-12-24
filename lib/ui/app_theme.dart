/// 耳语 Whisper - 主题
///
/// 深绿底、荧光绿主色、柔和的圆角。全应用只有这一套，不分浅色深色。
/// 颜色各管一件事：绿＝最该点的和在线，黄＝需要留意，红＝警告和危险。
/// 设计说明见 docs/ux-round-2026-12.md 第 6 节。
library;

import 'package:flutter/material.dart';

import 'motion.dart';

export 'motion.dart';

/// 应用主题：所有颜色都在这里，别的文件不写颜色字面值。
class AppTheme {
  /// 聊天区和空状态的背景。
  static const Color bg = Color(0xFF05080A);

  /// 边栏、标题栏、通话条、对话框。
  static const Color panel = Color(0xFF0A0F11);

  /// 输入框、邀请码和安全码的底。
  static const Color field = Color(0xFF10181A);

  /// 收到的气泡、文件卡、菜单、提示、头像。
  static const Color raised = Color(0xFF1A2527);

  /// 1px 描边，只用在输入框、对话框、菜单、次要按钮。
  static const Color border = Color(0xFF2A3A36);

  /// 栏与栏之间、标题栏下方的线，进度条的底。
  static const Color divider = Color(0xFF182220);

  /// 主色。只用在每个界面的主按钮、在线小圆点、打开的开关、进度条、链接、
  /// 键盘焦点框和光标。
  static const Color accent = Color(0xFF00F5A0);

  /// 主色的暗底：选中行、配对请求横幅。
  static const Color accentSoft = Color(0xFF0B2A22);

  /// 主色底上的字和图标。
  static const Color onAccent = Color(0xFF04110D);

  /// 自己发的气泡。
  static const Color sentBg = Color(0xFF0B3226);
  static const Color sentText = Color(0xFFE3FBF1);

  /// 警告和危险的底：未读数、挂断、不可恢复操作的确认键。
  static const Color alert = Color(0xFFFF3B3B);
  static const Color alertSoft = Color(0xFF2A0C0C);
  static const Color onAlert = Color(0xFF140303);

  /// 红字和红图标，比红底亮一点，暗底上才看得清。
  static const Color alertText = Color(0xFFFF5A52);

  /// 需要留意但不是错误：未验证、重连中、有新版本。
  static const Color amber = Color(0xFFFFD23F);

  /// 正文。
  static const Color text = Color(0xFFE2F1EB);

  /// 选中行里的名字，比正文再亮一点。
  static const Color textBright = Color(0xFFEFFFF8);

  /// 副标题、说明、普通图标。
  static const Color text2 = Color(0xFF8FB3A7);

  /// 占位字、发送状态、不能点的按钮。不用在自己发的气泡上。
  static const Color text3 = Color(0xFF6F9488);

  /// 鼠标悬停在可点的行上时的底色。
  static const Color hover = Color(0xFF121A1C);

  /// 铺在任何底色上的悬停、按下。
  static const Color hoverTint = Color(0x12FFFFFF);
  static const Color pressTint = Color(0x1FFFFFFF);

  /// 对话框后面的遮罩、大图查看的工具栏。
  static const Color scrim = Color(0xCC05080A);

  /// 对话框和菜单的投影。
  static const List<BoxShadow> popupShadow = [
    BoxShadow(color: Color(0x80000000), blurRadius: 32, offset: Offset(0, 12)),
  ];

  /// 圆角：按钮、菜单、提示、普通输入框。
  static const double radius = 10;
  static const BorderRadius corners = BorderRadius.all(Radius.circular(radius));

  /// 图片、卡片、对话框。
  static const BorderRadius cardCorners = BorderRadius.all(Radius.circular(14));

  /// 卡片里隔 8 再放一块时用：14 − 8。
  static const BorderRadius innerCorners = BorderRadius.all(Radius.circular(6));

  /// 聊天输入框。
  static const BorderRadius composerCorners = BorderRadius.all(
    Radius.circular(20),
  );

  /// 圆形和胶囊形：头像、未读数、开关、发送按钮。
  static const BorderRadius pill = BorderRadius.all(Radius.circular(999));

  /// 气泡：靠自己一侧的下角小一点。
  static BorderRadius bubbleCorners({required bool isSent}) =>
      const BorderRadius.all(Radius.circular(16)).copyWith(
        bottomLeft: isSent ? null : const Radius.circular(5),
        bottomRight: isSent ? const Radius.circular(5) : null,
      );

  static const String fontFamily = 'Inter';
  static const String monoFamily = 'JetBrains Mono';

  /// 中文字体兜底。没有打包中文字体，不写这个的话各平台回退到的中文字体不一样。
  static const List<String> fontFallback = [
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
  ];

  /// 等宽数字：时长、大小、百分比跳动时不左右晃。
  static const List<FontFeature> tabularFigures = [
    FontFeature.tabularFigures(),
  ];

  /// 等宽字，只给邀请码、安全码、指纹用。
  static TextStyle mono({
    Color color = text2,
    double size = 12,
    FontWeight weight = FontWeight.w400,
    double? letterSpacing,
    double? height,
  }) {
    return TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: fontFallback,
      color: color,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  static const TextStyle _buttonText = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w600,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
  );

  static ButtonStyle _button({
    required Color? background,
    required Color foreground,
  }) {
    // 底色和描边由 [ButtonSkin] 画（按下时连同外框一起缩小），Material 本身透明。
    return ButtonStyle(
      backgroundColor: WidgetStateProperty.all(Colors.transparent),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? text3 : foreground,
      ),
      side: WidgetStateProperty.all(BorderSide.none),
      overlayColor: WidgetStateProperty.all(Colors.transparent),
      elevation: WidgetStateProperty.all(0),
      shadowColor: WidgetStateProperty.all(Colors.transparent),
      shape: WidgetStateProperty.all(
        const RoundedRectangleBorder(borderRadius: corners),
      ),
      minimumSize: WidgetStateProperty.all(const Size(0, 36)),
      padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 16),
      ),
      textStyle: WidgetStateProperty.all(_buttonText),
      iconSize: WidgetStateProperty.all(16),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      animationDuration: Motion.fast,
      mouseCursor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
      ),
      backgroundBuilder: (context, states, child) =>
          ButtonSkin(states: states, fill: background, child: child),
    );
  }

  /// 主按钮：一个界面里最该点的那个。
  static final ButtonStyle primaryButton = _button(
    background: accent,
    foreground: onAccent,
  );

  /// 次要按钮：描边，没有底。
  static final ButtonStyle secondaryButton = _button(
    background: null,
    foreground: text,
  );

  /// 危险确认：挂断、不可恢复操作的确认键。
  static final ButtonStyle dangerFilledButton = _button(
    background: alert,
    foreground: onAlert,
  );

  static OutlineInputBorder _inputBorder(Color color) => OutlineInputBorder(
    borderRadius: corners,
    borderSide: BorderSide(color: color),
  );

  static ThemeData get dark {
    const base = TextStyle(
      color: text,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
    );
    return ThemeData(
      useMaterial3: false,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      canvasColor: panel,
      colorScheme: const ColorScheme.dark(
        primary: accent,
        onPrimary: onAccent,
        secondary: accent,
        onSecondary: onAccent,
        surface: panel,
        onSurface: text,
        error: alertText,
        onError: onAlert,
      ),
      dividerColor: divider,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      // 桌面端不要水波纹，悬停和按下只换底色。
      splashFactory: NoSplash.splashFactory,
      // 默认在 Windows 上会把输入框压矮 8，和旁边的按钮对不齐
      visualDensity: VisualDensity.standard,
      hoverColor: hoverTint,
      highlightColor: hoverTint,
      focusColor: pressTint,
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: border,
      ),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: Color(0x5500F5A0),
        selectionHandleColor: accent,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: const BoxDecoration(
          color: raised,
          borderRadius: corners,
          boxShadow: popupShadow,
        ),
        textStyle: base.copyWith(fontSize: 12),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: panel,
        elevation: 0,
        barrierColor: scrim,
        shape: const RoundedRectangleBorder(
          borderRadius: cardCorners,
          side: BorderSide(color: border),
        ),
        titleTextStyle: base.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: base.copyWith(
          color: text2,
          fontSize: 13.5,
          height: 1.6,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: raised,
        elevation: 12,
        shadowColor: Colors.black,
        shape: const RoundedRectangleBorder(
          borderRadius: corners,
          side: BorderSide(color: border),
        ),
        textStyle: base.copyWith(fontSize: 13.5),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: raised,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: corners),
        contentTextStyle: base.copyWith(fontSize: 13),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStateProperty.all(border),
      ),
      textTheme: TextTheme(
        titleMedium: base.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
        bodyLarge: base.copyWith(fontSize: 16),
        bodyMedium: base.copyWith(fontSize: 14),
        bodySmall: base.copyWith(color: text2, fontSize: 12),
        labelLarge: base.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      iconTheme: const IconThemeData(color: text2, size: 20),
      dividerTheme: const DividerThemeData(
        color: divider,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: field,
        hoverColor: Colors.transparent,
        hintStyle: base.copyWith(color: text3, fontSize: 14),
        errorStyle: base.copyWith(color: alertText, fontSize: 12),
        border: _inputBorder(border),
        enabledBorder: _inputBorder(border),
        focusedBorder: _inputBorder(accent),
        errorBorder: _inputBorder(alertText),
        focusedErrorBorder: _inputBorder(alertText),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
      ),
      // Filled＝主按钮，Outlined 和 Text＝次要按钮；
      // 不可恢复的操作用 [dangerFilledButton] 单独指定。
      filledButtonTheme: FilledButtonThemeData(style: primaryButton),
      outlinedButtonTheme: OutlinedButtonThemeData(style: secondaryButton),
      textButtonTheme: TextButtonThemeData(style: secondaryButton),
    );
  }
}

/// 安全状态
enum SecurityStatus { verified, unverified }

/// 安全状态徽章：常驻显示。核对过是浅色的盾牌，没核对过是黄色的。
class SecurityIcon extends StatelessWidget {
  final SecurityStatus status;
  final double size;

  const SecurityIcon({super.key, required this.status, this.size = 16});

  @override
  Widget build(BuildContext context) {
    final verified = status == SecurityStatus.verified;
    return Icon(
      verified ? Icons.verified_user_outlined : Icons.gpp_maybe_outlined,
      size: size,
      color: verified ? AppTheme.text2 : AppTheme.amber,
      semanticLabel: verified ? '已验证' : '未验证',
    );
  }
}

/// 联系人的头像：圆形，放名字的第一个字。在线时右下角有一个荧光绿的小圆点。
class ContactMark extends StatelessWidget {
  const ContactMark({
    super.key,
    required this.name,
    this.online = false,
    this.size = 36,
    this.ring = AppTheme.panel,
  });

  final String name;
  final bool online;
  final double size;

  /// 小圆点外面那圈的颜色，要和头像所在的底色一样。
  final Color ring;

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final initial = trimmed.isEmpty
        ? '?'
        : String.fromCharCodes(trimmed.runes.take(1)).toUpperCase();
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppTheme.raised,
              shape: BoxShape.circle,
            ),
            child: Text(
              initial,
              style: TextStyle(
                color: AppTheme.text2,
                fontSize: size * 0.4,
                fontWeight: FontWeight.w500,
                height: 1,
              ),
            ),
          ),
          if (online)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                key: const ValueKey('online-dot'),
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: AppTheme.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: ring, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 对话框：标题栏（标题 + 关闭）、内容、右对齐的按钮。
class TermDialog extends StatelessWidget {
  const TermDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
    this.width = 440,
    this.closable = true,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;
  final double width;

  /// 右上角的关闭按钮能不能点；正在做不能中断的事时给 false。
  final bool closable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        constraints: BoxConstraints(maxWidth: width),
        decoration: const BoxDecoration(
          color: AppTheme.panel,
          borderRadius: AppTheme.cardCorners,
          border: Border.fromBorderSide(BorderSide(color: AppTheme.border)),
          boxShadow: AppTheme.popupShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: theme.dialogTheme.titleTextStyle,
                    ),
                  ),
                  TermIconButton(
                    tooltip: '关闭',
                    icon: Icons.close,
                    iconSize: 18,
                    size: 32,
                    onPressed: closable ? () => closeTermDialog(context) : null,
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  0,
                  20,
                  actions.isEmpty ? 20 : 8,
                ),
                child: DefaultTextStyle.merge(
                  style: theme.dialogTheme.contentTextStyle,
                  child: content,
                ),
              ),
            ),
            if (actions.isNotEmpty)
              Padding(
                // 内容滚动时在这里被切断，和按钮隔开一点
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: actions,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 窗口底部的一句提示；上一句还没消失的话马上换成新的。
void showToast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.maybeOf(context)
    ?..removeCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: Duration(seconds: error ? 4 : 2),
        backgroundColor: error ? AppTheme.alertSoft : null,
      ),
    );
}

/// 细进度线。
class ThinProgress extends StatelessWidget {
  const ThinProgress({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 4,
      borderRadius: AppTheme.pill,
    );
  }
}

/// 开关。[onChanged] 为 null 时不可点。空格和回车也能拨。
class TermSwitch extends StatelessWidget {
  const TermSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final on = value && onChanged != null;
    return Semantics(
      toggled: value,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Pressable(
          onPressed: onChanged == null ? null : () => onChanged(!value),
          focusCorners: AppTheme.pill,
          scale: Motion.widePressedScale,
          builder: (context, states) => SizedBox(
            height: 28,
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: Motion.slide,
                curve: Motion.curve,
                width: 40,
                height: 24,
                padding: const EdgeInsets.all(3),
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: on ? AppTheme.accent : AppTheme.border,
                  borderRadius: AppTheme.pill,
                ),
                child: AnimatedContainer(
                  duration: Motion.slide,
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: on
                        ? AppTheme.onAccent
                        : onChanged == null
                        ? AppTheme.text3
                        : AppTheme.text,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 有底色的圆形图标按钮：发送、去掉附件、回到底部。
class RoundIconButton extends StatelessWidget {
  const RoundIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 28,
    this.hitSize = 28,
    this.iconSize = 16,
    this.background = AppTheme.accent,
    this.foreground = AppTheme.onAccent,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// 看得见的直径。
  final double size;

  /// 能点的范围，不小于 28。
  final double hitSize;
  final double iconSize;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onPressed: onPressed,
        focusCorners: AppTheme.pill,
        builder: (context, states) {
          final disabled = states.contains(WidgetState.disabled);
          return SizedBox.square(
            dimension: hitSize,
            child: Center(
              child: AnimatedContainer(
                duration: Motion.fast,
                curve: Motion.curve,
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: disabled
                      ? AppTheme.raised
                      : solidTint(background, states),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: iconSize,
                  color: disabled ? AppTheme.text3 : foreground,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
