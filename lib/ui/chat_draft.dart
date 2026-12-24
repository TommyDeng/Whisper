/// 每个联系人各一份没发出去的草稿：文字和附件。只在内存里，退出应用就没了。
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'chat_images.dart';

/// 一次最多放多少个附件。
const int kMaxAttachments = 20;

/// 附件栏里的一个文件。
class DraftAttachment {
  DraftAttachment({
    required this.path,
    required this.size,
    this.isPasted = false,
  });

  final String path;
  final int size;

  /// 粘贴的图片：文件是我们自己存的，去掉时要一起删掉。
  final bool isPasted;

  String get name => p.basename(path);

  bool get isImage => isImageFileName(path);
}

/// 往附件栏里放文件的结果：没放进去的各有几个。
typedef AddResult = ({int added, int folders, int unreadable, int overflow});

/// 一个联系人的草稿。聊天页来来去去，草稿一直是同一份，
/// 所以粘贴、发送失败这类晚一步才有结果的操作也不会写到别人那里。
class ChatDraft extends ChangeNotifier {
  final TextEditingController text = TextEditingController();
  final _attachments = <DraftAttachment>[];

  List<DraftAttachment> get attachments => List.unmodifiable(_attachments);

  /// 把 [paths] 放进附件栏。文件夹和读不到的不收，超过 [kMaxAttachments] 的不收。
  Future<AddResult> addPaths(List<String> paths, {bool pasted = false}) async {
    var folders = 0;
    var unreadable = 0;
    final ready = <DraftAttachment>[];
    for (final path in paths) {
      try {
        final stat = await FileStat.stat(path);
        if (stat.type == FileSystemEntityType.directory) {
          folders++;
        } else if (stat.type == FileSystemEntityType.notFound) {
          unreadable++;
        } else {
          ready.add(
            DraftAttachment(path: path, size: stat.size, isPasted: pasted),
          );
        }
      } on FileSystemException {
        unreadable++;
      }
    }
    final room = kMaxAttachments - _attachments.length;
    final fits = ready.take(room < 0 ? 0 : room).toList();
    if (fits.isNotEmpty) {
      _attachments.addAll(fits);
      notifyListeners();
    }
    return (
      added: fits.length,
      folders: folders,
      unreadable: unreadable,
      overflow: ready.length - fits.length,
    );
  }

  /// 用户点了 ×。粘贴的图片连文件一起删。
  void remove(DraftAttachment item) {
    if (!_attachments.remove(item)) return;
    notifyListeners();
    if (item.isPasted) {
      File(item.path).delete().then<void>((_) {}, onError: (_) {});
    }
  }

  /// 交给发送队列了，从附件栏拿走（不删文件）。
  void take(Iterable<DraftAttachment> items) {
    final sent = items.toSet();
    _attachments.removeWhere(sent.contains);
    notifyListeners();
  }

  /// 没发成，放回最前面。宁可超过 [kMaxAttachments] 也不丢。
  void putBack(Iterable<DraftAttachment> items) {
    _attachments.insertAll(0, items);
    notifyListeners();
  }

  /// 没发成的文字放回输入框；用户这时已经打了新的字，就接在前面，不覆盖。
  void putBackText(String value) {
    final typed = text.text;
    final next = typed.isEmpty ? value : '$value\n$typed';
    final shift = next.length - typed.length;
    final at = text.selection;
    text.value = TextEditingValue(
      text: next,
      selection: at.isValid && typed.isNotEmpty
          ? TextSelection(
              baseOffset: at.baseOffset + shift,
              extentOffset: at.extentOffset + shift,
            )
          : TextSelection.collapsed(offset: next.length),
    );
  }

  void _clear() {
    _attachments.clear();
    text.clear();
    notifyListeners();
  }
}

/// 全部草稿，按联系人的设备 ID 取：重新配对换了会话，草稿还在。
class ChatDrafts {
  final _drafts = <String, ChatDraft>{};

  ChatDraft of(String deviceId) =>
      _drafts.putIfAbsent(deviceId, ChatDraft.new);

  /// 删除联系人时调用。聊天页可能还开着，所以只清空，不销毁。
  void remove(String deviceId) => _drafts.remove(deviceId)?._clear();

  /// 清除本机全部数据时调用。
  void clear() {
    for (final draft in _drafts.values) {
      draft._clear();
    }
    _drafts.clear();
  }
}
