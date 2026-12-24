/// 从系统剪贴板粘贴到聊天里（文件、文字、图片）；以及把聊天里的图片放进剪贴板。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show Clipboard;
import 'package:super_clipboard/super_clipboard.dart';

import 'chat_images.dart';
import 'file_drop.dart' show readFilePath;

/// 从剪贴板读到的图片字节和格式名（png / jpeg / …）。
class ClipboardImageBytes {
  const ClipboardImageBytes({required this.bytes, required this.format});

  final Uint8List bytes;
  final String format;
}

/// 把图片写到 [directory]，文件名带时间戳。
Future<File> writeClipboardImageToTemp({
  required ClipboardImageBytes image,
  required Directory directory,
  DateTime? now,
}) async {
  final ext = clipboardImageExtension(image.format);
  final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final file = File('${directory.path}/whisper-paste-$stamp.$ext');
  await file.writeAsBytes(image.bytes, flush: true);
  return file;
}

/// 读系统剪贴板里的图片。没有图片或平台不支持时返回 null。
Future<ClipboardImageBytes?> readClipboardImageBytes() async {
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) return null;
  final reader = await clipboard.read();
  const candidates = <(FileFormat, String)>[
    (Formats.png, 'png'),
    (Formats.jpeg, 'jpeg'),
    (Formats.gif, 'gif'),
    (Formats.webp, 'webp'),
    (Formats.bmp, 'bmp'),
  ];
  for (final candidate in candidates) {
    final format = candidate.$1;
    if (!reader.canProvide(format)) continue;
    final bytes = await _readFile(reader, format);
    if (bytes != null && bytes.isNotEmpty) {
      return ClipboardImageBytes(bytes: bytes, format: candidate.$2);
    }
  }
  return null;
}

/// 粘贴得到的东西。
sealed class PastedContent {
  const PastedContent();
}

class PastedFiles extends PastedContent {
  const PastedFiles(this.paths);
  final List<String> paths;
}

class PastedText extends PastedContent {
  const PastedText(this.text);
  final String text;
}

class PastedImage extends PastedContent {
  const PastedImage(this.image);
  final ClipboardImageBytes image;
}

/// 剪贴板里的三类内容；测试时替换。
class PasteSource {
  const PasteSource();

  /// 在文件管理器里复制的文件。
  Future<List<String>> files() async {
    final reader = await SystemClipboard.instance?.read();
    if (reader == null) return const [];
    final paths = await Future.wait([
      for (final item in reader.items)
        if (item.canProvide(Formats.fileUri)) readFilePath(item),
    ]);
    return [...paths.nonNulls];
  }

  Future<String?> text() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  Future<ClipboardImageBytes?> image() => readClipboardImageBytes();
}

/// 按 文件 → 文字 → 图片 的先后取第一样有的。
///
/// 从 Excel 复制的内容同时带文字和图片，要的是文字，所以文字排在图片前面。
/// 某一类读不出来就看下一类。读图片可能要等一会儿，读之前先调 [beforeImage]。
Future<PastedContent?> readPaste(
  PasteSource source, {
  void Function()? beforeImage,
}) async {
  Future<T?> attempt<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  final files = await attempt<List<String>>(source.files);
  if (files != null && files.isNotEmpty) return PastedFiles(files);
  final text = await attempt(source.text);
  if (text != null && text.isNotEmpty) {
    // Windows 剪贴板里的换行是 \r\n
    return PastedText(text.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
  }
  beforeImage?.call();
  final image = await attempt(source.image);
  return image == null ? null : PastedImage(image);
}

Future<Uint8List?> _readFile(ClipboardReader reader, FileFormat format) {
  final done = Completer<Uint8List?>();
  final progress = reader.getFile(
    format,
    (file) async {
      try {
        done.complete(await file.readAll());
      } catch (_) {
        if (!done.isCompleted) done.complete(null);
      }
    },
    onError: (_) {
      if (!done.isCompleted) done.complete(null);
    },
  );
  if (progress == null) return Future<Uint8List?>.value(null);
  return done.future;
}

/// 把 [path] 这张图片以 PNG 放进系统剪贴板。
/// 文件读不了、解码失败或平台没有剪贴板时返回 false。
Future<bool> copyImageFileToClipboard(String path) async {
  try {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return false;
    final png = await imageBytesAsPng(await File(path).readAsBytes());
    final item = DataWriterItem(suggestedName: 'image.png');
    item.add(Formats.png(png));
    await clipboard.write([item]);
    return true;
  } catch (_) {
    return false;
  }
}
