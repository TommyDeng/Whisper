/// 聊天里的图片消息：根据文件名判断是否当作图片内联显示。
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'busy_action.dart';
import 'image_viewer.dart' show hiddenThumb;

export '../files/image_file.dart' show isImageFileName, isVideoFileName;

/// 把剪贴板图片存成临时文件时用的扩展名；不认识的按 png。
String clipboardImageExtension(String format) {
  final lower = format.toLowerCase();
  if (lower.contains('jpeg') || lower.contains('jpg')) return 'jpg';
  if (lower.contains('gif')) return 'gif';
  if (lower.contains('webp')) return 'webp';
  if (lower.contains('bmp')) return 'bmp';
  return 'png';
}

/// [bytes] 是否以 PNG 文件头开始。
bool isPngBytes(List<int> bytes) {
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (bytes.length < signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) return false;
  }
  return true;
}

/// 把一张图片转成 PNG：已经是 PNG 的原样返回，其它格式解码后重新编码（动图只取第一帧）。
/// 解码不了时抛异常。
Future<Uint8List> imageBytesAsPng(Uint8List bytes) async {
  if (isPngBytes(bytes)) return bytes;
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const FormatException('无法编码为 PNG');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// 图片右键菜单和大图工具栏的文字。
const String kCopyImageLabel = '复制图片';
const String kSaveImageLabel = '另存为…';

/// 在 [position]（全局坐标）弹出图片的右键菜单。
Future<void> showChatImageMenu(
  BuildContext context,
  Offset position, {
  VoidCallback? onCopy,
  VoidCallback? onSave,
}) async {
  await showTermMenuAt(context, position, [
    if (onCopy != null) (kCopyImageLabel, onCopy),
    if (onSave != null) (kSaveImageLabel, onSave),
  ]);
}

/// 在 [position]（全局坐标）弹出一个菜单，每项是（文字，点了做什么）。没有项时不弹。
Future<void> showTermMenuAt(
  BuildContext context,
  Offset position,
  List<(String, VoidCallback)> items,
) async {
  if (items.isEmpty) return;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final chosen = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromRect(
      position & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      for (final (label, action) in items)
        PopupMenuItem(value: action, child: Text(label)),
    ],
  );
  chosen?.call();
}

/// 聊天气泡里图片的最大显示尺寸（逻辑像素）。
const double kThumbWidth = 280;
const double kThumbHeight = 320;

/// 按气泡大小解码的图：原图解出来一张就能占几十到上百 MB 内存。
/// 看大图时先拿它占位，和气泡用的是同一份缓存。
ImageProvider chatThumbProvider(String path, double pixelRatio) => ResizeImage(
  FileImage(File(path)),
  width: (kThumbWidth * pixelRatio).ceil(),
  height: (kThumbHeight * pixelRatio).ceil(),
  policy: ResizeImagePolicy.fit,
);

/// 点开缩略图：[rect] 是它此刻在窗口里的位置，[token] 是它自己（见 [hiddenThumb]）。
typedef OpenChatImage = void Function(Rect rect, Object token);

/// 气泡里的缩略图。点一下（或回车）看大图，右键复制、另存。
class ChatImageThumb extends StatefulWidget {
  const ChatImageThumb({
    super.key,
    required this.path,
    required this.name,
    required this.textColor,
    this.busy = false,
    this.onOpen,
    this.onCopy,
    this.onSave,
  });

  final String path;
  final String name;

  /// 图片显示不出来时说明文字的颜色。
  final Color textColor;

  /// 正在复制或另存。
  final bool busy;
  final OpenChatImage? onOpen;
  final VoidCallback? onCopy;
  final VoidCallback? onSave;

  @override
  State<ChatImageThumb> createState() => _ChatImageThumbState();
}

class _ChatImageThumbState extends State<ChatImageThumb> {
  final _imageKey = GlobalKey();

  void _open() {
    final box = _imageKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    widget.onOpen?.call(rect, this);
  }

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onPressed: widget.onOpen == null ? null : _open,
      onSecondaryTapUp: (details) => showChatImageMenu(
        context,
        details.globalPosition,
        onCopy: widget.onCopy,
        onSave: widget.onSave,
      ),
      builder: (context, states) => ValueListenableBuilder<Object?>(
        valueListenable: hiddenThumb,
        builder: (context, hidden, child) =>
            Opacity(opacity: identical(hidden, this) ? 0 : 1, child: child),
        child: Container(
          foregroundDecoration: BoxDecoration(
            borderRadius: AppTheme.corners,
            border: states.contains(WidgetState.focused)
                ? Border.all(color: AppTheme.accent, width: 2)
                : null,
          ),
          constraints: const BoxConstraints(
            maxWidth: kThumbWidth,
            maxHeight: kThumbHeight,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ClipRRect(
                key: _imageKey,
                borderRadius: AppTheme.corners,
                child: Image(
                  image: chatThumbProvider(
                    widget.path,
                    MediaQuery.devicePixelRatioOf(context),
                  ),
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stack) => Text(
                    '无法显示图片：${widget.name}',
                    style: TextStyle(color: widget.textColor, fontSize: 14),
                  ),
                ),
              ),
              if (widget.busy)
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: AppTheme.scrim,
                    shape: BoxShape.circle,
                  ),
                  child: const BusySpinner(size: 18, color: AppTheme.text),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
