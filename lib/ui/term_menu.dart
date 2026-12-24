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
          child: Text(
            item.label,
            style: item.danger
                ? const TextStyle(color: AppTheme.alertText)
                : null,
          ),
        ),
    ],
  );
  chosen?.onSelected();
}
