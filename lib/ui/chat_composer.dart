/// 聊天输入区：附件栏、多行输入框、回形针和发送按钮。
///
/// 只管画和按键；发送、粘贴、选文件由聊天页做。
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'busy_action.dart';
import 'chat_draft.dart';
import 'chat_text.dart';
import 'file_transfer_ui.dart';

class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.draft,
    required this.focusNode,
    required this.burn,
    required this.attachBusy,
    required this.onAttach,
    required this.onSubmit,
    required this.onPaste,
    this.maxHeight = 480,
  });

  final ChatDraft draft;
  final FocusNode focusNode;

  /// 阅后即焚：能打字，不能发文件。
  final bool burn;
  final BusyController attachBusy;
  final Future<void> Function() onAttach;
  final VoidCallback onSubmit;
  final VoidCallback onPaste;

  /// 整个输入区最多占这么高；窗口矮的时候少显示几行，在框里滚动。
  final double maxHeight;

  static const int maxLines = 8;
  static const double _fontSize = 14.5;
  static const double _lineHeight = 1.45;

  @override
  Widget build(BuildContext context) {
    final line = _fontSize * _lineHeight;
    final lines = (maxHeight * 0.55 / line).floor().clamp(2, maxLines);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListenableBuilder(
            listenable: draft,
            builder: (context, _) => draft.attachments.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(left: 40, bottom: 8),
                    child: AttachmentTray(
                      items: draft.attachments,
                      onRemove: draft.remove,
                      disabled: burn,
                      maxHeight: math.min(
                        AttachmentTray.tileHeight * 2 + 8,
                        maxHeight * 0.35,
                      ),
                    ),
                  ),
          ),
          Row(
            // 按钮贴着最后一行
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: BusyIconButton(
                  tooltip: burn ? kBurnDisablesFileSend : '发送文件',
                  icon: Icons.attach_file,
                  controller: attachBusy,
                  system: true,
                  onRun: burn ? null : onAttach,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(child: _buildField(lines)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildField(int lines) {
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, child) => AnimatedContainer(
        duration: Motion.fast,
        decoration: BoxDecoration(
          color: AppTheme.field,
          borderRadius: AppTheme.corners,
          border: Border.all(
            color: focusNode.hasFocus ? AppTheme.accent : AppTheme.border,
          ),
        ),
        child: child,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Actions(
              // Ctrl+V、Shift+Insert 都走这里；右键菜单里的粘贴也调同一个函数
              actions: {
                PasteTextIntent: CallbackAction<PasteTextIntent>(
                  onInvoke: (_) {
                    onPaste();
                    return null;
                  },
                ),
              },
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: TextField(
                  controller: draft.text,
                  focusNode: focusNode,
                  autofocus: true,
                  minLines: 1,
                  maxLines: lines,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  style: const TextStyle(
                    color: AppTheme.text,
                    fontSize: _fontSize,
                    height: _lineHeight,
                  ),
                  contextMenuBuilder: _contextMenu,
                  decoration: InputDecoration(
                    hintText: burn ? '输入消息（阅后即焚）' : '输入消息',
                    hintStyle: const TextStyle(
                      color: AppTheme.text2,
                      fontSize: _fontSize,
                      height: _lineHeight,
                    ),
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.fromLTRB(14, 8.5, 8, 8.5),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(5),
            child: SquareIconButton(
              tooltip: '发送',
              icon: Icons.arrow_upward,
              size: 28,
              iconSize: 16,
              background: AppTheme.accent,
              foreground: AppTheme.onAccent,
              onPressed: onSubmit,
            ),
          ),
        ],
      ),
    );
  }

  /// 回车发送，Shift+回车和 Ctrl+回车换行；输入法组字时的回车留给输入法。
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final composing = draft.text.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed || keyboard.isControlPressed) {
      insertAtCursor(draft, focusNode, '\n');
    } else if (event is KeyDownEvent) {
      onSubmit(); // 按住不放只发一次
    }
    return KeyEventResult.handled;
  }

  Widget _contextMenu(BuildContext context, EditableTextState editable) {
    final value = editable.textEditingValue;
    final selected = value.selection.isValid && !value.selection.isCollapsed;
    return TermContextMenu(
      anchor: editable.contextMenuAnchors.primaryAnchor,
      items: [
        ContextMenuButtonItem(
          label: kCutLabel,
          onPressed: selected
              ? () => editable.cutSelection(SelectionChangedCause.toolbar)
              : null,
        ),
        ContextMenuButtonItem(
          label: kCopyLabel,
          onPressed: selected
              ? () => editable.copySelection(SelectionChangedCause.toolbar)
              : null,
        ),
        ContextMenuButtonItem(
          label: kPasteLabel,
          onPressed: () {
            editable.hideToolbar();
            onPaste();
          },
        ),
        ContextMenuButtonItem(
          label: kSelectAllLabel,
          onPressed: value.text.isEmpty
              ? null
              : () => editable.selectAll(SelectionChangedCause.toolbar),
        ),
      ],
    );
  }
}

/// 在光标处插入 [value]（有选中就替换），并把光标滚到看得见的地方。
///
/// 粘贴要等一会儿，这期间可能切走了联系人，输入框已经不在屏幕上：
/// 那就不给 [focusNode]，只改草稿。
void insertAtCursor(ChatDraft draft, FocusNode? focusNode, String value) {
  final current = draft.text.value;
  final selection = current.selection.isValid
      ? current.selection
      : TextSelection.collapsed(offset: current.text.length);
  final next = TextEditingValue(
    text: current.text.replaceRange(selection.start, selection.end, value),
    selection: TextSelection.collapsed(offset: selection.start + value.length),
  );
  final editable = focusNode?.context
      ?.findAncestorStateOfType<EditableTextState>();
  if (editable == null) {
    draft.text.value = next;
    return;
  }
  editable.userUpdateTextEditingValue(next, SelectionChangedCause.keyboard);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (editable.mounted) {
      editable.bringIntoView(editable.textEditingValue.selection.extent);
    }
  });
}

/// 输入框上方的附件：图片画缩略图，其它画图标、名字和大小；每个都能去掉。
class AttachmentTray extends StatefulWidget {
  const AttachmentTray({
    super.key,
    required this.items,
    required this.onRemove,
    this.disabled = false,
    this.maxHeight = tileHeight * 2 + 8,
  });

  final List<DraftAttachment> items;
  final ValueChanged<DraftAttachment> onRemove;

  /// 阅后即焚开着：附件留着，但现在发不了。
  final bool disabled;
  final double maxHeight;

  static const double tileHeight = 64;

  @override
  State<AttachmentTray> createState() => _AttachmentTrayState();
}

class _AttachmentTrayState extends State<AttachmentTray> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.disabled)
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text(
              '阅后即焚开着时不能发文件，关掉后可以接着发。',
              style: TextStyle(color: AppTheme.amber, fontSize: 12),
            ),
          ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              child: Opacity(
                opacity: widget.disabled ? 0.5 : 1,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in widget.items)
                      _AttachmentTile(
                        key: ObjectKey(item),
                        item: item,
                        onRemove: () => widget.onRemove(item),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AttachmentTile extends StatelessWidget {
  const _AttachmentTile({
    super.key,
    required this.item,
    required this.onRemove,
  });

  final DraftAttachment item;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    const size = AttachmentTray.tileHeight;
    final Widget body = item.isImage
        ? _thumb(context)
        : SizedBox(width: 220, child: _card(trailing: 30));
    return Tooltip(
      message: '${item.name}（${formatFileSize(item.size)}）',
      waitDuration: const Duration(milliseconds: 800),
      child: SizedBox(
        height: size,
        child: Stack(
          children: [
            body,
            Positioned(
              right: 2,
              top: 2,
              child: SquareIconButton(
                tooltip: '去掉 ${item.name}',
                icon: Icons.close,
                size: 28,
                iconSize: 14,
                background: AppTheme.panel,
                foreground: AppTheme.text,
                borderColor: AppTheme.border,
                onPressed: onRemove,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _thumb(BuildContext context) {
    const size = AttachmentTray.tileHeight;
    final pixels = (size * 2 * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Container(
      width: size * 1.25,
      height: size,
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: AppTheme.corners,
        border: Border.all(color: AppTheme.border),
      ),
      decoration: const BoxDecoration(
        color: AppTheme.field,
        borderRadius: AppTheme.corners,
      ),
      child: Image(
        image: ResizeImage(
          FileImage(File(item.path)),
          width: pixels,
          height: pixels,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.cover,
        semanticLabel: item.name,
        errorBuilder: (context, error, stack) => const Center(
          child: Icon(Icons.broken_image_outlined, color: AppTheme.text2),
        ),
      ),
    );
  }

  Widget _card({required double trailing}) {
    return Container(
      padding: EdgeInsets.only(left: 12, right: trailing + 6),
      decoration: BoxDecoration(
        color: AppTheme.field,
        borderRadius: AppTheme.corners,
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.insert_drive_file_outlined,
            size: 20,
            color: AppTheme.text2,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppTheme.text, fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  formatFileSize(item.size),
                  style: const TextStyle(
                    color: AppTheme.text2,
                    fontSize: 12,
                    fontFeatures: AppTheme.tabularFigures,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
