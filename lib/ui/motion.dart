/// 动效：按钮的悬停 / 按下、对话框弹出、聊天区切换。
///
/// 全应用的按钮都走这里的两套外观：
/// - Material 按钮（Filled / Outlined / Text）由 [AppTheme] 的 ButtonStyle 调 [ButtonSkin]；
/// - 图标按钮用 [TermIconButton] 和 [RoundIconButton]，底下都是 [Pressable]。
/// 两套的手感一样：悬停有变化、按下缩小一点、松开弹回；键盘停在上面时外面有一圈焦点框。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';

/// 动效时长和曲线。
abstract final class Motion {
  /// 悬停、按下的颜色和缩放。
  static const Duration fast = Duration(milliseconds: 110);

  /// 开关滑动、聊天区换人。
  static const Duration slide = Duration(milliseconds: 150);

  /// 对话框、通话条。
  static const Duration medium = Duration(milliseconds: 200);

  static const Curve curve = Curves.easeOutCubic;

  /// 图标按钮按下时缩到多大。
  static const double pressedScale = 0.94;

  /// 宽的（有字的按钮、图片、卡片）缩得少一点，边上移动的距离才差不多。
  static const double widePressedScale = 0.97;

  /// 按下状态至少保持这么久，快速点击也能看到「按下去再弹起来」。
  static const Duration minPress = Duration(milliseconds: 90);
}

/// 主按钮和红按钮的底色：悬停、按下都压暗，白字才一直看得清。
Color solidTint(Color color, Set<WidgetState> states) =>
    states.contains(WidgetState.pressed)
    ? Color.lerp(color, Colors.black, 0.18)!
    : states.contains(WidgetState.hovered)
    ? Color.lerp(color, Colors.black, 0.08)!
    : color;

/// 其它有底色的控件（横幅、附件的 ×、回到底部）：在原来的底色上铺一层悬停、按下。
Color layerTint(BuildContext context, Color color, Set<WidgetState> states) =>
    states.contains(WidgetState.pressed)
    ? Color.alphaBlend(context.colors.pressTint, color)
    : states.contains(WidgetState.hovered)
    ? Color.alphaBlend(context.colors.hoverTint, color)
    : color;

/// 键盘焦点框：[child] 外面隔一点的一圈主色线。画在外面，不占地方。
class FocusRing extends StatelessWidget {
  const FocusRing({
    super.key,
    required this.visible,
    required this.corners,
    required this.child,
  });

  final bool visible;

  /// [child] 自己的圆角。
  final BorderRadius corners;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: visible
          ? _RingPainter(corners, context.colors.link)
          : null,
      child: child,
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.corners, this.color);

  final BorderRadius corners;
  final Color color;

  static const double _gap = 2;
  static const double _width = 2;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      corners.toRRect(Offset.zero & size).inflate(_gap + _width / 2),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = _width,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.corners != corners || oldDelegate.color != color;
}

/// Material 按钮的外观：底色、描边、按下缩放。
///
/// 由 [AppTheme] 里各档 ButtonStyle 的 `backgroundBuilder` 调用；按钮本身的 Material
/// 是透明的，看得见的部分全在这里画，所以缩放的是整个按钮而不只是文字。
class ButtonSkin extends StatelessWidget {
  const ButtonSkin({
    super.key,
    required this.states,
    required this.fill,
    this.line,
    required this.child,
  });

  final Set<WidgetState> states;

  /// 平时的底色；null 表示描边按钮。
  final Color? fill;

  /// 描边按钮的描边颜色；不给就是普通描边色。
  final Color? line;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final disabled = states.contains(WidgetState.disabled);
    final pressed = !disabled && states.contains(WidgetState.pressed);
    final hovered = !disabled && states.contains(WidgetState.hovered);
    final fill = this.fill;
    final Color background;
    if (fill != null) {
      background = disabled ? context.colors.raised : solidTint(fill, states);
    } else {
      background = pressed
          ? context.colors.pressTint
          : hovered
          ? context.colors.hoverTint
          : Colors.transparent;
    }
    return AnimatedScale(
      scale: pressed ? Motion.widePressedScale : 1,
      duration: Motion.fast,
      curve: Motion.curve,
      child: FocusRing(
        visible: !disabled && states.contains(WidgetState.focused),
        corners: AppTheme.corners,
        child: AnimatedContainer(
          duration: Motion.fast,
          curve: Motion.curve,
          decoration: BoxDecoration(
            color: background,
            borderRadius: AppTheme.corners,
            border: fill == null
                ? Border.all(color: line ?? context.colors.border)
                : null,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 自己画外观的可点控件：管悬停、按下、键盘激活，外观交给 [builder]。
///
/// 按下时整体缩小一点，松开弹回；[onPressed] 为 null 时不可点、不响应悬停。
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onPressed,
    required this.builder,
    this.onSecondaryTapUp,
    this.scale = Motion.pressedScale,
    this.focusCorners = AppTheme.corners,
  });

  final VoidCallback? onPressed;
  final GestureTapUpCallback? onSecondaryTapUp;

  /// 按下时缩到多大。
  final double scale;

  /// 焦点框的圆角，和外观一致。能点的范围比看得见的大时传 null，由 [builder] 自己画。
  final BorderRadius? focusCorners;

  /// 按状态画外观；状态里可能有 hovered、pressed、focused、disabled。
  final Widget Function(BuildContext context, Set<WidgetState> states) builder;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;
  DateTime? _pressedAt;
  Timer? _release;

  bool get _enabled => widget.onPressed != null;

  @override
  void didUpdateWidget(Pressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _hovered = false;
      _pressed = false;
    }
  }

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  void _down() {
    if (!_enabled) return;
    _release?.cancel();
    _pressedAt = DateTime.now();
    setState(() => _pressed = true);
  }

  /// 松开：按下不到 [Motion.minPress] 的话等一等再弹起，快速点击也有动作。
  void _up() {
    final at = _pressedAt;
    _pressedAt = null;
    if (at == null) return;
    final left = Motion.minPress - DateTime.now().difference(at);
    if (left <= Duration.zero) {
      if (mounted) setState(() => _pressed = false);
      return;
    }
    _release = Timer(left, () {
      if (mounted && _pressedAt == null) setState(() => _pressed = false);
    });
  }

  void _activate() {
    _down();
    _up();
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final states = <WidgetState>{
      if (!_enabled) WidgetState.disabled,
      if (_enabled && _hovered) WidgetState.hovered,
      if (_enabled && _focused) WidgetState.focused,
      if (_enabled && _pressed) WidgetState.pressed,
    };
    return Semantics(
      button: true,
      enabled: _enabled,
      child: FocusableActionDetector(
        enabled: _enabled,
        mouseCursor: _enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _enabled ? (_) => _down() : null,
          onTapUp: _enabled ? (_) => _up() : null,
          onTapCancel: _enabled ? _up : null,
          onTap: widget.onPressed,
          onSecondaryTapUp: widget.onSecondaryTapUp,
          child: AnimatedScale(
            scale: states.contains(WidgetState.pressed) ? widget.scale : 1,
            duration: Motion.fast,
            curve: Motion.curve,
            child: FocusRing(
              visible:
                  widget.focusCorners != null &&
                  states.contains(WidgetState.focused),
              corners: widget.focusCorners ?? AppTheme.corners,
              child: widget.builder(context, states),
            ),
          ),
        ),
      ),
    );
  }
}

/// 无底色的图标按钮：标题栏、输入栏、对话框关闭键。
///
/// 悬停时铺一层浅底、图标变成正文色，按下缩小。替代 Material 2 的 IconButton
/// （它不认 ButtonStyle，没法和别的按钮做成一样的手感）。
class TermIconButton extends StatelessWidget {
  const TermIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 36,
    this.iconSize = 20,
    this.color,
    this.hoverColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;

  /// 平时的图标颜色；不给就是普通图标色，悬停时变成正文色。
  final Color? color;

  /// 悬停时的图标颜色；不给的话普通图标变成正文色，有颜色的保持原色。
  final Color? hoverColor;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onPressed: onPressed,
        builder: (context, states) {
          final disabled = states.contains(WidgetState.disabled);
          final active =
              states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed);
          final Color fg = disabled
              ? context.colors.text3
              : active
              ? (hoverColor ?? color ?? context.colors.text)
              : color ?? context.colors.text2;
          return AnimatedContainer(
            duration: Motion.fast,
            curve: Motion.curve,
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: states.contains(WidgetState.pressed)
                  ? context.colors.pressTint
                  : active
                  ? context.colors.hoverTint
                  : Colors.transparent,
              borderRadius: AppTheme.corners,
            ),
            child: Center(
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: fg),
                duration: Motion.fast,
                builder: (context, value, _) =>
                    Icon(icon, size: iconSize, color: value),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 弹出对话框：淡入、从略小放大到原大、略微上移。
///
/// 用法和 [showDialog] 一样；所有对话框都走这里，进出场动作统一。
Future<T?> showTermDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    // 遮罩由 [_Scrim] 画：交给路由的颜色在弹出那一刻就定死了，系统切换深浅不会跟着变
    barrierColor: Colors.transparent,
    transitionDuration: Motion.medium,
    pageBuilder: (context, animation, secondaryAnimation) => SafeArea(
      child: _DialogPage(dismissible: barrierDismissible, builder: builder),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) => Stack(
      fit: StackFit.expand,
      children: [
        _Scrim(animation: animation),
        TermPopTransition(animation: animation, child: child),
      ],
    ),
  );
}

/// 对话框后面的遮罩，随对话框淡入淡出。
class _Scrim extends StatelessWidget {
  const _Scrim({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: FadeTransition(
        opacity: CurveTween(curve: Curves.ease).animate(animation),
        child: ColoredBox(color: context.colors.scrim),
      ),
    );
  }
}

/// 给对话框垫一个透明的 Scaffold：对话框开着时，提示显示在它上面，不被遮罩压暗。
class _DialogPage extends StatelessWidget {
  const _DialogPage({required this.dismissible, required this.builder});

  final bool dismissible;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    void dismiss() {
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        unawaited(Navigator.of(context).maybePop());
      }
    }

    // Scaffold 会拦下 Esc（留给侧边抽屉用）和点在对话框外面的点击，这里接回去。
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Actions(
        actions: {
          if (dismissible)
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) => dismiss(),
            ),
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (dismissible)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: dismiss,
              ),
            Builder(builder: builder),
          ],
        ),
      ),
    );
  }
}

/// 关掉 [context] 所在的对话框。已经在关的不再关：连点几下不会把下面的页面也退掉。
void closeTermDialog<T>(BuildContext context, [T? result]) {
  if (ModalRoute.of(context)?.isCurrent ?? false) {
    Navigator.of(context).pop(result);
  }
}

/// 对话框和大图查看的进出场：淡入 + 放大 + 上移 8px。
class TermPopTransition extends StatelessWidget {
  const TermPopTransition({
    super.key,
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Motion.curve,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.015),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.95, end: 1).animate(curved),
          child: child,
        ),
      ),
    );
  }
}

/// 聊天区换人、单栏进出聊天时的过渡：新内容淡入并从右边滑进来一点。
class PaneSwitcher extends StatelessWidget {
  const PaneSwitcher({super.key, required this.child});

  /// 要换内容时给它换一个 key。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Motion.slide,
      switchInCurve: Motion.curve,
      switchOutCurve: Curves.easeInCubic,
      // 旧内容直接叠在下面淡出，不和新内容抢位置。外面那层始终都在、key 不变：
      // 只给旧的加一层，它就会被重建一次，丢掉滚动位置，还会把焦点抢回去。
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: [
          for (final pane in [...previous, ?current])
            IgnorePointer(
              key: pane.key,
              ignoring: pane != current,
              child: pane,
            ),
        ],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.02, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: child,
    );
  }
}
