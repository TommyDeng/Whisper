/// 耳语 Whisper - 主题
///
/// 深色（石墨蓝）和浅色两套颜色，跟着系统切换；圆角柔和，主色蓝只用在重点处。
/// 设计说明见 docs/ux-round-2026-12.md 第 6 节。
library;

import 'package:flutter/material.dart';

import 'motion.dart';

export 'motion.dart';

/// 一套颜色。深色叫石墨蓝，另一套是浅色，跟着系统切换；界面里用 `context.colors` 取。
///
/// 颜色各管一件事：蓝＝最该点的，绿＝在线，黄＝需要留意，红＝警告和危险。
/// 不要把取到的颜色存进字段或静态变量，系统切换深浅后它就是旧的了。
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors._({
    required this.brightness,
    required this.bg,
    required this.panel,
    required this.field,
    required this.raised,
    required this.popup,
    required this.avatar,
    required this.hover,
    required this.border,
    required this.divider,
    required this.focusLine,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.link,
    required this.selection,
    required this.online,
    required this.sentBg,
    required this.sentText,
    required this.sentText2,
    required this.sentTile,
    required this.sentLine,
    required this.sentSelection,
    required this.alert,
    required this.onAlert,
    required this.alertSoft,
    required this.alertText,
    required this.amber,
    required this.text,
    required this.textBright,
    required this.text2,
    required this.text3,
    required this.hoverTint,
    required this.pressTint,
    required this.scrim,
    required this.overlay,
    required this.shadow,
  });

  final Brightness brightness;

  /// 聊天区和空状态的背景。
  final Color bg;

  /// 边栏、标题栏、通话条、对话框。
  final Color panel;

  /// 输入框、邀请码、安全码的底；收到的文件卡里的图标块。
  final Color field;

  /// 收到的气泡、文件卡、传输条、附件卡；不能点的实心按钮。
  final Color raised;

  /// 浮层：菜单、短提示、悬停说明，都描边。
  final Color popup;

  /// 头像底。
  final Color avatar;

  /// 鼠标悬停在联系人行上时的底色。
  final Color hover;

  /// 1px 描边，只用在输入框、对话框、菜单、次要按钮；关着的开关。
  final Color border;

  /// 栏与栏之间、标题栏下方的线。
  final Color divider;

  /// 聊天输入框聚焦时的描边。它几乎一直有焦点，不用主色。
  final Color focusLine;

  /// 主色，只用在底上：主按钮、发送、打开的开关。
  final Color accent;

  /// 主色底上的字和图标，开关的圆钮。
  final Color onAccent;

  /// 主色的淡底：选中行、配对请求横幅。
  final Color accentSoft;

  /// 主色用在字和细线上的版本：链接、进度条、键盘焦点框、光标、普通输入框聚焦的描边。
  final Color link;

  /// 选中文字的底。
  final Color selection;

  /// 在线圆点。
  final Color online;

  /// 自己发的气泡。里面只用 [sentText] 和 [sentText2]，不用红字、黄字和普通文字色。
  final Color sentBg;

  /// 自己气泡里的正文、链接、图标、按钮字。
  final Color sentText;

  /// 自己气泡里的小字。
  final Color sentText2;

  /// 自己气泡里文件卡的图标块。
  final Color sentTile;

  /// 自己气泡里按钮的描边。
  final Color sentLine;

  /// 自己气泡里选中文字的底。
  final Color sentSelection;

  /// 警告和危险的底：未读数、挂断、不可恢复操作的确认键。
  final Color alert;

  /// 红底上的字。
  final Color onAlert;

  /// 失败的传输条、出错提示的底。
  final Color alertSoft;

  /// 红字和红图标。
  final Color alertText;

  /// 需要留意但不是错误：未验证、重连中、有新版本。
  final Color amber;

  /// 正文。
  final Color text;

  /// 选中行里的名字，比正文再清楚一点。
  final Color textBright;

  /// 副标题、说明、普通图标。
  final Color text2;

  /// 占位字、发送状态、不能点的字。不用在自己发的气泡上。
  final Color text3;

  /// 铺在任何底色上的悬停。
  final Color hoverTint;

  /// 铺在任何底色上的按下。
  final Color pressTint;

  /// 对话框后面的遮罩。
  final Color scrim;

  /// 拖放提示的底、图片上“进行中”的底、看大图的工具栏。
  final Color overlay;

  /// 对话框和菜单的投影颜色。
  final Color shadow;

  /// 石墨蓝。
  static const AppColors dark = AppColors._(
    brightness: Brightness.dark,
    bg: Color(0xFF17181B),
    panel: Color(0xFF1F2024),
    field: Color(0xFF18191D),
    raised: Color(0xFF2D2F36),
    popup: Color(0xFF33363E),
    avatar: Color(0xFF3A3D46),
    hover: Color(0xFF26282D),
    border: Color(0xFF45474F),
    divider: Color(0xFF2E3036),
    focusLine: Color(0xFF6C707B),
    accent: Color(0xFF2D6FE0),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFF2A3B58),
    link: Color(0xFF82B2FF),
    selection: Color(0x5582B2FF),
    online: Color(0xFF34C76F),
    sentBg: Color(0xFF28559F),
    sentText: Color(0xFFFFFFFF),
    sentText2: Color(0xFFCFDEF8),
    sentTile: Color(0x2E000000),
    sentLine: Color(0x4DFFFFFF),
    sentSelection: Color(0x59000000),
    alert: Color(0xFFD5383F),
    onAlert: Color(0xFFFFFFFF),
    alertSoft: Color(0xFF3D2528),
    alertText: Color(0xFFFF8781),
    amber: Color(0xFFF2C14E),
    text: Color(0xFFECEDF0),
    textBright: Color(0xFFFFFFFF),
    text2: Color(0xFFB0B3BC),
    text3: Color(0xFF989BA5),
    hoverTint: Color(0x12FFFFFF),
    pressTint: Color(0x1FFFFFFF),
    scrim: Color(0xB30B0C0F),
    overlay: Color(0xCC0E0F12),
    shadow: Color(0x80000000),
  );

  /// 浅色。
  static const AppColors light = AppColors._(
    brightness: Brightness.light,
    bg: Color(0xFFFFFFFF),
    panel: Color(0xFFF4F5F7),
    field: Color(0xFFFFFFFF),
    raised: Color(0xFFECEDF1),
    popup: Color(0xFFFFFFFF),
    avatar: Color(0xFFD9DCE4),
    hover: Color(0xFFE9EAEF),
    border: Color(0xFFCDD0D8),
    divider: Color(0xFFE1E3E8),
    focusLine: Color(0xFF868C99),
    accent: Color(0xFF1F68DB),
    onAccent: Color(0xFFFFFFFF),
    accentSoft: Color(0xFFD9E6FC),
    link: Color(0xFF1A5BC4),
    selection: Color(0x551A5BC4),
    online: Color(0xFF178A44),
    sentBg: Color(0xFF1D60CC),
    sentText: Color(0xFFFFFFFF),
    sentText2: Color(0xFFE2ECFD),
    sentTile: Color(0x26000000),
    sentLine: Color(0x66FFFFFF),
    sentSelection: Color(0x59000000),
    alert: Color(0xFFCF2F38),
    onAlert: Color(0xFFFFFFFF),
    alertSoft: Color(0xFFFBE6E6),
    alertText: Color(0xFFB9222B),
    amber: Color(0xFF7F5400),
    text: Color(0xFF1C1D21),
    textBright: Color(0xFF0D0E11),
    text2: Color(0xFF565A65),
    text3: Color(0xFF646873),
    hoverTint: Color(0x0D000000),
    pressTint: Color(0x1A000000),
    scrim: Color(0x59101318),
    overlay: Color(0xD9F4F5F7),
    shadow: Color(0x33000000),
  );

  /// 二维码不跟着切换：始终白底深码，扫得出来。
  static const Color qrBackground = Color(0xFFFFFFFF);
  static const Color qrForeground = Color(0xFF111318);

  /// 对话框和菜单的投影。
  List<BoxShadow> get popupShadow => [
    BoxShadow(color: shadow, blurRadius: 32, offset: const Offset(0, 12)),
  ];

  /// 浮层的外观：菜单、悬停说明、短提示。
  BoxDecoration popupDecoration({Color? fill, bool shadow = true}) =>
      BoxDecoration(
        color: fill ?? popup,
        borderRadius: AppTheme.corners,
        border: Border.all(color: border),
        boxShadow: shadow ? popupShadow : null,
      );

  /// 主按钮：一个界面里最该点的那个。
  ButtonStyle get primaryButton =>
      AppTheme._button(this, background: accent, foreground: onAccent);

  /// 次要按钮：描边，没有底。
  ButtonStyle get secondaryButton => AppTheme._button(this, foreground: text);

  /// 自己发的气泡里的次要按钮。
  ButtonStyle get sentButton => AppTheme._button(
    this,
    foreground: sentText,
    disabled: sentText2,
    line: sentLine,
  );

  /// 危险确认：挂断、不可恢复操作的确认键。
  ButtonStyle get dangerFilledButton =>
      AppTheme._button(this, background: alert, foreground: onAlert);

  /// 只有写死的两套，没有要改的。
  @override
  AppColors copyWith() => this;

  /// 切换不做渐变，直接换。
  @override
  AppColors lerp(AppColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

extension AppColorsContext on BuildContext {
  /// 当前这套颜色；系统切换深浅时，用到它的地方会重画。
  AppColors get colors {
    final theme = Theme.of(this);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light);
  }
}

/// 应用主题：形状、字体和按钮的画法。颜色都在 [AppColors] 里，别的文件不写颜色字面值。
class AppTheme {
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
    required Color color,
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

  static ButtonStyle _button(
    AppColors colors, {
    Color? background,
    required Color foreground,
    Color? disabled,
    Color? line,
  }) {
    // 底色和描边由 [ButtonSkin] 画（按下时连同外框一起缩小），Material 本身透明。
    return ButtonStyle(
      backgroundColor: WidgetStateProperty.all(Colors.transparent),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? disabled ?? colors.text3
            : foreground,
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
      backgroundBuilder: (context, states, child) => ButtonSkin(
        states: states,
        fill: background,
        line: line,
        child: child,
      ),
    );
  }

  static OutlineInputBorder _inputBorder(Color color) => OutlineInputBorder(
    borderRadius: corners,
    borderSide: BorderSide(color: color),
  );

  static final ThemeData dark = _theme(AppColors.dark);
  static final ThemeData light = _theme(AppColors.light);

  static ThemeData _theme(AppColors colors) {
    final scheme = colors.brightness == Brightness.dark
        ? ColorScheme.dark
        : ColorScheme.light;
    final base = TextStyle(
      color: colors.text,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
    );
    return ThemeData(
      useMaterial3: false,
      brightness: colors.brightness,
      extensions: [colors],
      scaffoldBackgroundColor: colors.bg,
      canvasColor: colors.panel,
      colorScheme: scheme(
        primary: colors.accent,
        onPrimary: colors.onAccent,
        secondary: colors.accent,
        onSecondary: colors.onAccent,
        surface: colors.panel,
        onSurface: colors.text,
        error: colors.alertText,
        onError: colors.onAlert,
      ),
      dividerColor: colors.divider,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      // 桌面端不要水波纹，悬停和按下只换底色。
      splashFactory: NoSplash.splashFactory,
      // 默认在 Windows 上会把输入框压矮 8，和旁边的按钮对不齐
      visualDensity: VisualDensity.standard,
      // 悬停、按下、焦点都由控件自己画。Material 自带的那层记着刚悬停时的透明度，
      // 系统切换深浅后不会更新。
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      focusColor: Colors.transparent,
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colors.link,
        linearTrackColor: colors.border,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: colors.link,
        selectionColor: colors.selection,
        selectionHandleColor: colors.link,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: colors.popupDecoration(),
        textStyle: base.copyWith(fontSize: 12),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.panel,
        elevation: 0,
        barrierColor: colors.scrim,
        shape: RoundedRectangleBorder(
          borderRadius: cardCorners,
          side: BorderSide(color: colors.border),
        ),
        titleTextStyle: base.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: base.copyWith(
          color: colors.text2,
          fontSize: 13.5,
          height: 1.6,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.popup,
        elevation: 12,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: corners,
          side: BorderSide(color: colors.border),
        ),
        textStyle: base.copyWith(fontSize: 13.5),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // 底、描边和内边距由 [_Toast] 画
        backgroundColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: corners),
        contentTextStyle: base.copyWith(fontSize: 13),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStateProperty.all(colors.border),
      ),
      textTheme: TextTheme(
        titleMedium: base.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
        bodyLarge: base.copyWith(fontSize: 16),
        bodyMedium: base.copyWith(fontSize: 14),
        bodySmall: base.copyWith(color: colors.text2, fontSize: 12),
        labelLarge: base.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      iconTheme: IconThemeData(color: colors.text2, size: 20),
      dividerTheme: DividerThemeData(
        color: colors.divider,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.field,
        hoverColor: Colors.transparent,
        hintStyle: base.copyWith(color: colors.text3, fontSize: 14),
        errorStyle: base.copyWith(color: colors.alertText, fontSize: 12),
        border: _inputBorder(colors.border),
        enabledBorder: _inputBorder(colors.border),
        focusedBorder: _inputBorder(colors.link),
        errorBorder: _inputBorder(colors.alertText),
        focusedErrorBorder: _inputBorder(colors.alertText),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
      ),
      // Filled＝主按钮，Outlined 和 Text＝次要按钮；
      // 不可恢复的操作用 [dangerFilledButton] 单独指定。
      filledButtonTheme: FilledButtonThemeData(style: colors.primaryButton),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: colors.secondaryButton,
      ),
      textButtonTheme: TextButtonThemeData(style: colors.secondaryButton),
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
      color: verified ? context.colors.text2 : context.colors.amber,
      semanticLabel: verified ? '已验证' : '未验证',
    );
  }
}

/// 联系人的头像：圆形，放名字的第一个字。在线时右下角有一个绿色的小圆点。
class ContactMark extends StatelessWidget {
  const ContactMark({
    super.key,
    required this.name,
    this.online = false,
    this.size = 36,
    this.ring,
  });

  final String name;
  final bool online;
  final double size;

  /// 小圆点外面那圈的颜色，要和头像所在的底色一样；不给就是面板色。
  final Color? ring;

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
            decoration: BoxDecoration(
              color: context.colors.avatar,
              shape: BoxShape.circle,
            ),
            child: Text(
              initial,
              style: TextStyle(
                color: context.colors.text2,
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
                  color: context.colors.online,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: ring ?? context.colors.panel,
                    width: 2,
                  ),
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
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: AppTheme.cardCorners,
          border: Border.fromBorderSide(
            BorderSide(color: context.colors.border),
          ),
          boxShadow: context.colors.popupShadow,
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
        padding: EdgeInsets.zero,
        content: _Toast(text, error: error),
        duration: Duration(seconds: error ? 4 : 2),
      ),
    );
}

/// 提示的外观。自己画底色，是因为交给 [SnackBar] 的颜色在弹出那一刻就定死了，
/// 显示期间系统切换深浅不会跟着变。
class _Toast extends StatelessWidget {
  const _Toast(this.text, {required this.error});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: context.colors.popupDecoration(
        fill: error ? context.colors.alertSoft : null,
        shadow: false,
      ),
      child: Text(text),
    );
  }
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
                  color: on ? context.colors.accent : context.colors.border,
                  borderRadius: AppTheme.pill,
                ),
                child: AnimatedContainer(
                  duration: Motion.slide,
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: on
                        ? context.colors.onAccent
                        : onChanged == null
                        ? context.colors.text3
                        : context.colors.onAccent,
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
    this.background,
    this.foreground,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// 看得见的直径。
  final double size;

  /// 能点的范围，不小于 28。
  final double hitSize;
  final double iconSize;

  /// 不给就是主色底、白图标。
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final background = this.background;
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
                      ? context.colors.raised
                      : background == null
                      ? solidTint(context.colors.accent, states)
                      : layerTint(context, background, states),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: iconSize,
                  color: disabled
                      ? context.colors.text3
                      : foreground ?? context.colors.onAccent,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
