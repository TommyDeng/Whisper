/// 弹出菜单：右键菜单和「更多」都走这里。
library;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// 菜单里的一项。
class TermMenuItem {
  const TermMenuItem(this.label, this.onSelected, {this.danger = false});

  final String label;
  final VoidCallback onSelected;

  /// 不能恢复的操作，红字。
  final bool danger;
}

/// 贴着 [anchor]（全局坐标）的下沿弹出菜单；右键时给一个大小为零的框。没有项时不弹。
///
/// 上下键选，回车执行，Esc 收起。
Future<void> showTermMenu(
  BuildContext context,
  Rect anchor,
  List<TermMenuItem> items,
) async {
  if (items.isEmpty) return;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final chosen = await showMenu<TermMenuItem>(
    context: context,
    constraints: const BoxConstraints(minWidth: 160),
    popUpAnimationStyle: const AnimationStyle(
      duration: Motion.slide,
      reverseDuration: Motion.fast,
    ),
    position: RelativeRect.fromLTRB(
      anchor.left,
      anchor.bottom,
      overlay.size.width - anchor.right,
      0,
    ),
    items: [
      for (final item in items)
        PopupMenuItem(
          value: item,
          height: 36,
          padding: EdgeInsets.zero,
          child: TermMenuRow(label: item.label, danger: item.danger),
        ),
    ],
  );
  chosen?.onSelected();
}

/// 菜单里一行的外观：悬停铺一层淡底，键盘停在上面时深一点；危险项铺淡红底，红字才够清楚。
///
/// 颜色在画的时候才取，菜单开着时系统切换深浅也跟着变。
class TermMenuRow extends StatefulWidget {
  const TermMenuRow({
    super.key,
    required this.label,
    this.danger = false,
    this.enabled = true,
  });

  final String label;
  final bool danger;
  final bool enabled;

  @override
  State<TermMenuRow> createState() => _TermMenuRowState();
}

class _TermMenuRowState extends State<TermMenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = widget.enabled;
    final focused =
        (Focus.maybeOf(context)?.hasPrimaryFocus ?? false) &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: Motion.fast,
        color: !enabled || !(focused || _hovered)
            ? Colors.transparent
            : widget.danger
            ? colors.alertSoft
            : focused
            ? colors.pressTint
            : colors.hoverTint,
        height: 36,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          widget.label,
          style: TextStyle(
            color: !enabled
                ? colors.text3
                : widget.danger
                ? colors.alertText
                : colors.text,
            fontSize: 13.5,
          ),
        ),
      ),
    );
  }
}
