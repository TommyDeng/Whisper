/// 确认对话框：一句说明、取消和确认。
library;

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'busy_action.dart';

/// 问一句，点了确认返回 true；取消、按 Esc、点外面都是 false。
///
/// 回车等于点确认；[danger]（不能恢复的操作）时确认键是红底，回车等于取消。
/// 给了 [onConfirm] 的话，点确认后对话框留着、显示进行中，做完才关，期间不能操作别的。
Future<bool> showTermConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  bool danger = false,
  Future<void> Function()? onConfirm,
}) async {
  final confirmed = await showTermDialog<bool>(
    context: context,
    builder: (context) => _ConfirmDialog(
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      danger: danger,
      onConfirm: onConfirm,
    ),
  );
  return confirmed ?? false;
}

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.danger,
    required this.onConfirm,
  });

  final String title;
  final String body;
  final String confirmLabel;
  final bool danger;
  final Future<void> Function()? onConfirm;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _busy = BusyController();

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } finally {
      if (mounted) closeTermDialog(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.onConfirm;
    return ListenableBuilder(
      listenable: _busy,
      builder: (context, _) {
        final running = _busy.running;
        return PopScope(
          canPop: !running,
          child: TermDialog(
            title: widget.title,
            tag: widget.danger ? 'DANGER_' : 'CONFIRM_',
            width: 400,
            closable: !running,
            content: Text(widget.body),
            actions: [
              TextButton(
                autofocus: widget.danger,
                onPressed: running
                    ? null
                    : () => closeTermDialog(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                autofocus: !widget.danger,
                style: widget.danger ? AppTheme.dangerFilledButton : null,
                onPressed: action == null
                    ? () => closeTermDialog(context, true)
                    : () => _busy.run(() => _run(action)),
                child: BusyLabel(widget.confirmLabel, busy: _busy.showing),
              ),
            ],
          ),
        );
      },
    );
  }
}
