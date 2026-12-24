/// 聊天里的文件发送、进度和保存界面。
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../files/file_cipher.dart' show FileCipher;
import 'app_theme.dart';
import 'busy_action.dart';
import 'chat_images.dart';

/// 下载前和下载失败时展示的说明。
const String kOneTimeDownloadNotice = '一个文件只能成功下载一次，下载后中继上就删了。';

/// 阅后即焚开启时，发文件按钮上的说明。
const String kBurnDisablesFileSend = '阅后即焚开启时不能发文件。文件消息不支持阅后即焚。';

/// 本地已保存过、但磁盘上的文件已经不在时的说明（收到的文件不能再下一次）。
const String kLocalFileMissing = '本地文件已不在原来的位置。一个文件只能成功下载一次，无法再从中继下载。';

/// 自己发出的文件，源文件已经不在原来的位置。
const String kSourceFileMissing = '源文件已不在原来的位置。';

/// 大文件直传进行中的说明。
const String kDirectTransferNotice = '正在直传，请双方保持在线。文件不经服务器中转。';

/// 收到直传请求时的说明。
const String kDirectIncomingNotice = '对方要向你发送一个文件。双方必须同时在线，文件走点对点直连，不会经过服务器中转。';

/// 直传文件本地已经不在时的说明。
const String kDirectLocalMissing = '本地文件已不在原来的位置。大文件不会存在服务器上，无法再次下载。';

/// 把传输失败原因变成一句中文人话。未知原因按 [failed] 处理。
String fileTransferErrorText(String? code) {
  return switch (code) {
    'too-large' => '文件太大，不能超过 100 MB。',
    'too-large-direct' => '文件太大，不能超过 100 GB。',
    'offline' => '对方不在线，无法点对点直传。',
    'no-direct' => '两台电脑之间没能建立直连，文件无法直传。',
    'busy' => '对方正忙，请稍后再试。',
    'declined' => '对方拒绝了这次文件传输。',
    'timeout' => '对方没有接受这次传输。',
    'network' => '网络出错，请稍后重试。',
    'not-found' => '文件已过期或已被下载过。$kOneTimeDownloadNotice',
    'corrupt' => '文件在传输中损坏，无法保存。',
    'changed' => '源文件在上传过程中被改动或无法读取。',
    'rejected' => '中继拒绝了这次传输。',
    'failed' || _ => '传输失败，请稍后重试。',
  };
}

/// 把字节数写成短的可读大小，例如 `800 B`、`1.5 KB`、`12 MB`。
String formatFileSize(int bytes) {
  final n = bytes < 0 ? 0 : bytes;
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${_oneDecimal(n / 1024)} KB';
  if (n < 1024 * 1024 * 1024) return '${_oneDecimal(n / (1024 * 1024))} MB';
  return '${_oneDecimal(n / (1024 * 1024 * 1024))} GB';
}

String _oneDecimal(double value) =>
    value >= 10 ? value.round().toString() : value.toStringAsFixed(1);

/// 选要发送的文件，或选下载保存位置。
///
/// 正式环境用 [DesktopFileLocationPicker]（系统对话框）；测试里换成假的。
abstract class FileLocationPicker {
  /// 可以一次选多个；取消返回空表。
  Future<List<String>> pickSources();

  /// [suggestedName] 必须是对方文件消息的 safeName，不能用对方给的原始文件名。
  Future<String?> pickSavePath({required String suggestedName});
}

class DesktopFileLocationPicker implements FileLocationPicker {
  const DesktopFileLocationPicker();

  @override
  Future<List<String>> pickSources() async => [
    for (final file in await openFiles())
      if (file.path.isNotEmpty) file.path,
  ];

  @override
  Future<String?> pickSavePath({required String suggestedName}) async {
    final location = await getSaveLocation(suggestedName: suggestedName);
    final path = location?.path;
    if (path == null || path.isEmpty) return null;
    return path;
  }
}

/// 在文件管理器里打开 [path] 所在的位置。
Future<void> revealFileInFolder(String path) async {
  if (Platform.isWindows) {
    await Process.start('explorer', ['/select,${p.normalize(path)}']);
  } else if (Platform.isLinux) {
    await Process.start('xdg-open', [p.dirname(path)]);
  } else if (Platform.isMacOS) {
    await Process.start('open', ['-R', path]);
  }
}

/// 目标已存在时询问是否覆盖。用户取消或关掉对话框返回 false。
Future<bool> confirmOverwrite(BuildContext context, String name) async {
  final result = await showTermDialog<bool>(
    context: context,
    builder: (context) => TermDialog(
      title: '文件已存在',
      tag: 'CONFIRM_',
      width: 400,
      content: Text('“$name”已经存在，要覆盖吗？'),
      actions: [
        // 覆盖不能恢复，直接按回车是取消
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('覆盖'),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// 确认经服务器中转发送时的标题。
const String kRelayConfirmTitle = '经服务器发送？';

/// 确认按钮。
const String kRelayConfirmSend = '确认发送';

/// 无法中转时的标题。
const String kRelayUnavailableTitle = '无法发送';

String _relayReason(String reason) =>
    reason == 'no-direct' ? '当前没有点对点直连' : '对方现在不在线';

/// 请用户确认后再走中转的说明。[reason] 为 `offline` 或 `no-direct`。
///
/// [size] 是能中转的 [count] 个文件一共多大；[skipped] 是另外几个超过上限的。
String relayConfirmBody({
  required String reason,
  required int size,
  int count = 1,
  int skipped = 0,
}) {
  final why = _relayReason(reason);
  final what = count == 1 ? '文件' : '$count 个文件';
  final total = count == 1
      ? '大小 ${formatFileSize(size)}（中转上限 100 MB）'
      : '一共 ${formatFileSize(size)}（中转上限每个 100 MB）';
  final rest = skipped == 0 ? '' : '另有 $skipped 个超过上限，不能经过服务器发送，会留在输入框上方。';
  return '$why。$what会先加密，再上传到服务器，最多保留 7 天，对方下载后删除。$total。$rest确认发送吗？';
}

/// 不能走中转时的说明（每个都超过 100 MiB）。[size] 是一共多大。
String relayUnavailableBody({
  required String reason,
  required int size,
  int count = 1,
}) {
  final why = _relayReason(reason);
  final what = count == 1
      ? '文件大小 ${formatFileSize(size)}，超过'
      : '这 $count 个文件都超过';
  return '$why，且$what 100 MB 的中转上限，不能经过服务器发送。请在双方在线且可直连时再试。';
}

/// 这么大的文件能不能经服务器中转。
bool canRelay(int size) => size <= FileCipher.maxFileBytes;

/// 一批文件（[sizes]）直传不了，问用户要不要经服务器中转，只问一次。
///
/// 用户同意返回 true：这时只能发 [canRelay] 的那些。用户取消、关掉对话框，
/// 或一个都不能中转（只给说明）时返回 false。
Future<bool> confirmRelaySend(
  BuildContext context, {
  required String reason,
  required List<int> sizes,
}) async {
  final fits = sizes.where(canRelay).toList();
  int sum(List<int> values) => values.fold(0, (total, size) => total + size);
  if (fits.isEmpty) {
    await showTermDialog<void>(
      context: context,
      builder: (context) => TermDialog(
        title: kRelayUnavailableTitle,
        tag: 'CONFIRM_',
        width: 400,
        content: Text(
          relayUnavailableBody(
            reason: reason,
            size: sum(sizes),
            count: sizes.length,
          ),
        ),
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    return false;
  }
  final result = await showTermDialog<bool>(
    context: context,
    builder: (context) => TermDialog(
      title: kRelayConfirmTitle,
      tag: 'CONFIRM_',
      width: 400,
      content: Text(
        relayConfirmBody(
          reason: reason,
          size: sum(fits),
          count: fits.length,
          skipped: sizes.length - fits.length,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text(kRelayConfirmSend),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// 还没开始传的文件：一行字加一个取消。
class FileQueuedTile extends StatelessWidget {
  const FileQueuedTile({
    super.key,
    required this.name,
    required this.onCancel,
    this.needsConfirm = false,
    this.waitingForPeer = false,
  });

  final String name;
  final VoidCallback onCancel;

  /// 直传走不通，等用户决定要不要中转。
  final bool needsConfirm;

  /// 对方正在传别的文件，会自动再试。
  final bool waitingForPeer;

  @override
  Widget build(BuildContext context) {
    final label = needsConfirm
        ? '等你确认'
        : waitingForPeer
        ? '对方正在传别的文件，稍后自动再试'
        : '排队中';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 2, 10, 2),
        decoration: BoxDecoration(
          color: AppTheme.field,
          borderRadius: AppTheme.corners,
          border: Border.all(color: AppTheme.divider),
        ),
        child: Row(
          children: [
            const Icon(Icons.schedule, size: 16, color: AppTheme.text2),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$label · $name',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppTheme.text2, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: onCancel,
              style: _compact(AppTheme.plainButton),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 还没有变成消息的上传（进行中或失败），画在输入栏上方。
class FileUploadTile extends StatelessWidget {
  const FileUploadTile({
    super.key,
    required this.name,
    required this.progress,
    required this.total,
    this.error,
    this.isDirect = false,
    required this.onCancel,
  });

  final String name;

  /// 已传的字节数；变化时只重画进度条。
  final ValueListenable<int> progress;
  final int total;
  final String? error;
  final bool isDirect;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final failed = error != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: failed ? AppTheme.alertSoft : AppTheme.field,
          borderRadius: AppTheme.corners,
          border: Border.all(
            color: failed ? AppTheme.alertBorder : AppTheme.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    failed ? Icons.error_outline : Icons.upload_outlined,
                    size: 16,
                    color: failed ? AppTheme.alert : AppTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      failed ? '发送失败：$name' : '正在发送 $name',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: failed ? AppTheme.alert : AppTheme.text,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onCancel,
                    style: _compact(AppTheme.plainButton),
                    child: Text(failed ? '关闭' : '取消'),
                  ),
                ],
              ),
              if (failed)
                Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 4),
                  child: Text(
                    fileTransferErrorText(error),
                    style: const TextStyle(color: AppTheme.alert, fontSize: 12),
                  ),
                )
              else ...[
                if (isDirect)
                  const Padding(
                    padding: EdgeInsets.only(right: 8, bottom: 4),
                    child: Text(
                      kDirectTransferNotice,
                      style: TextStyle(color: AppTheme.text2, fontSize: 11.5),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                  child: _ProgressLine(
                    progress: progress,
                    total: total,
                    color: AppTheme.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 文件消息气泡的正文（外层对齐和发送状态由 [ChatBubble] 负责）。
class FileMessageBody extends StatelessWidget {
  const FileMessageBody({
    super.key,
    required this.name,
    required this.size,
    required this.isSent,
    this.isDirect = false,
    this.localPath,
    this.localMissing = false,
    this.downloadProgress,
    this.downloadTotal,
    this.downloadError,
    this.onDownload,
    this.onCancelDownload,
    this.onRetry,
    this.onDismiss,
    this.onReveal,
    this.busy = false,
    this.onViewImage,
    this.onCopyImage,
    this.onSaveImage,
    this.onOpen,
  });

  final String name;
  final int size;
  final bool isSent;
  final bool isDirect;
  final String? localPath;
  final bool localMissing;
  final ValueListenable<int>? downloadProgress;
  final int? downloadTotal;
  final String? downloadError;
  final VoidCallback? onDownload;
  final VoidCallback? onCancelDownload;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;
  final VoidCallback? onReveal;

  /// 这条消息上点的操作还没结束：按钮（或图片）画成进行中。
  final bool busy;

  /// 仅图片：点开看大图。
  final OpenChatImage? onViewImage;

  /// 仅图片：复制到剪贴板、另存到别处，在右键菜单里。
  final VoidCallback? onCopyImage;
  final VoidCallback? onSaveImage;

  /// 用系统程序打开已在本机的文件（视频点开就是播放）。
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final fg = isSent ? AppTheme.sentText : AppTheme.text;
    const muted = AppTheme.text2;
    final failed = downloadError != null;
    final downloading =
        !failed && downloadTotal != null && onCancelDownload != null;
    final saved = localPath != null && !localMissing && !downloading && !failed;

    final showImage = saved && isImageFileName(name) && localPath != null;

    // 已经在本机的图片只显示图片本身，不再带文件名、大小和「已保存」。
    if (showImage) {
      return ChatImageThumb(
        path: localPath!,
        name: name,
        textColor: fg,
        busy: busy,
        onOpen: onViewImage,
        onCopy: onCopyImage,
        onSave: onSaveImage,
      );
    }

    final video = isVideoFileName(name);
    if (saved && video && onOpen != null) {
      return VideoMessageCard(
        name: name,
        size: size,
        onPlay: onOpen!,
        onReveal: onReveal,
        busy: busy,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                color: AppTheme.accentSoft,
                borderRadius: AppTheme.corners,
              ),
              child: Icon(
                video ? Icons.movie_outlined : Icons.insert_drive_file_outlined,
                size: 18,
                color: AppTheme.accent,
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatFileSize(size),
                    style: AppTheme.mono(color: muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (downloading) ...[
          const SizedBox(height: 8),
          _ProgressLine(
            progress: downloadProgress ?? const AlwaysStoppedAnimation(0),
            total: downloadTotal!,
            color: AppTheme.accent,
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onCancelDownload,
              style: _compact(AppTheme.plainButton),
              child: const Text('取消'),
            ),
          ),
        ] else if (failed) ...[
          const SizedBox(height: 6),
          Text(
            fileTransferErrorText(downloadError),
            style: const TextStyle(color: AppTheme.alert, fontSize: 12),
          ),
          const SizedBox(height: 2),
          if (!isDirect)
            Text(
              kOneTimeDownloadNotice,
              style: const TextStyle(color: muted, fontSize: 11.5),
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onRetry != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 8),
                  child: TextButton(
                    onPressed: onRetry,
                    style: _compact(AppTheme.secondaryButton),
                    child: BusyLabel('重试', busy: busy),
                  ),
                ),
              if (onDismiss != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: TextButton(
                    onPressed: onDismiss,
                    style: _compact(AppTheme.plainButton),
                    child: const Text('关闭'),
                  ),
                ),
            ],
          ),
        ] else if (saved) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('已保存', style: TextStyle(color: muted, fontSize: 12)),
              if (onReveal != null) ...[
                const SizedBox(width: 10),
                TextButton(
                  onPressed: onReveal,
                  style: _compact(AppTheme.secondaryButton),
                  child: BusyLabel('打开所在位置', busy: busy),
                ),
              ],
            ],
          ),
        ] else if (localMissing) ...[
          const SizedBox(height: 6),
          Text(
            isSent
                ? kSourceFileMissing
                : (isDirect ? kDirectLocalMissing : kLocalFileMissing),
            style: const TextStyle(color: muted, fontSize: 11.5),
          ),
        ] else if (onDownload != null) ...[
          const SizedBox(height: 6),
          Text(
            kOneTimeDownloadNotice,
            style: const TextStyle(color: muted, fontSize: 11.5),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onDownload,
              style: _compact(AppTheme.primaryButton),
              child: BusyLabel('下载', busy: busy),
            ),
          ),
        ],
      ],
    );
  }
}

/// 视频消息的卡片：16:9 的暗框，中间是播放键，下面是文件名和大小。
///
/// 点卡片用系统播放器打开；右键可以播放或打开所在位置。
class VideoMessageCard extends StatelessWidget {
  const VideoMessageCard({
    super.key,
    required this.name,
    required this.size,
    required this.onPlay,
    this.onReveal,
    this.busy = false,
  });

  final String name;
  final int size;
  final VoidCallback onPlay;
  final VoidCallback? onReveal;

  /// 正在叫系统播放器打开。
  final bool busy;

  static const double width = 280;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '用系统播放器打开',
      waitDuration: const Duration(milliseconds: 800),
      child: Pressable(
        onPressed: onPlay,
        onSecondaryTapUp: (details) => showTermMenuAt(
          context,
          details.globalPosition,
          [('播放', onPlay), if (onReveal != null) ('打开所在位置', onReveal!)],
        ),
        builder: (context, states) {
          final active =
              states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused);
          return SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: AnimatedContainer(
                    duration: Motion.fast,
                    decoration: BoxDecoration(
                      color: AppTheme.bg,
                      borderRadius: AppTheme.corners,
                      border: Border.all(
                        color: active ? AppTheme.accent : AppTheme.border,
                      ),
                    ),
                    child: Stack(
                      children: [
                        const Positioned(
                          left: 10,
                          top: 8,
                          child: TagLabel('VIDEO_', color: AppTheme.text3),
                        ),
                        Center(
                          child: AnimatedContainer(
                            duration: Motion.fast,
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: active
                                  ? AppTheme.accent
                                  : AppTheme.accentSoft,
                              borderRadius: AppTheme.corners,
                              border: Border.all(color: AppTheme.accent),
                              boxShadow: active ? AppTheme.glow : null,
                            ),
                            child: busy
                                ? Center(
                                    child: BusySpinner(
                                      size: 20,
                                      color: active
                                          ? AppTheme.onAccent
                                          : AppTheme.accent,
                                    ),
                                  )
                                : Icon(
                                    Icons.play_arrow_rounded,
                                    size: 30,
                                    color: active
                                        ? AppTheme.onAccent
                                        : AppTheme.accent,
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.text,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(formatFileSize(size), style: AppTheme.mono()),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 用系统默认程序打开文件（视频就是系统播放器）。
Future<void> openFileWithSystem(String path) async {
  if (Platform.isWindows) {
    await Process.start('explorer', [p.normalize(path)]);
  } else if (Platform.isLinux) {
    await Process.start('xdg-open', [path]);
  } else if (Platform.isMacOS) {
    await Process.start('open', [path]);
  }
}

/// 对方发来的大文件直传请求，画在输入栏上方。
class FileIncomingTile extends StatelessWidget {
  const FileIncomingTile({
    super.key,
    required this.name,
    required this.size,
    required this.progress,
    required this.total,
    this.error,
    this.needsAccept = false,
    this.busy = false,
    this.onAccept,
    this.onDecline,
    this.onCancel,
  });

  final String name;
  final int size;
  final ValueListenable<int> progress;
  final int total;
  final String? error;
  final bool needsAccept;

  /// 点了「接受」，正在选保存位置。
  final bool busy;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final failed = error != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: failed ? AppTheme.alertSoft : AppTheme.field,
          borderRadius: AppTheme.corners,
          border: Border.all(
            color: failed ? AppTheme.alertBorder : AppTheme.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    failed ? Icons.error_outline : Icons.download_outlined,
                    size: 16,
                    color: failed ? AppTheme.alert : AppTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      failed
                          ? '接收失败：$name'
                          : '收到文件 $name（${formatFileSize(size)}）',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: failed ? AppTheme.alert : AppTheme.text,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  if (needsAccept) ...[
                    TextButton(
                      onPressed: onDecline,
                      style: _compact(AppTheme.dangerButton),
                      child: const Text('拒绝'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: onAccept,
                      style: _compact(AppTheme.primaryButton),
                      child: BusyLabel('接受', busy: busy),
                    ),
                  ] else
                    TextButton(
                      onPressed: onCancel,
                      style: _compact(AppTheme.plainButton),
                      child: Text(failed ? '关闭' : '取消'),
                    ),
                ],
              ),
              if (failed)
                Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 4),
                  child: Text(
                    fileTransferErrorText(error),
                    style: const TextStyle(color: AppTheme.alert, fontSize: 12),
                  ),
                )
              else if (needsAccept)
                const Padding(
                  padding: EdgeInsets.only(right: 8, bottom: 4),
                  child: Text(
                    kDirectIncomingNotice,
                    style: TextStyle(color: AppTheme.text2, fontSize: 11.5),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                  child: _ProgressLine(
                    progress: progress,
                    total: total,
                    color: AppTheme.accent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({
    required this.progress,
    required this.total,
    required this.color,
  });

  final ValueListenable<int> progress;
  final int total;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (context, done, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlowProgress(
              value: total <= 0 ? 0.0 : (done / total).clamp(0.0, 1.0),
              color: color,
            ),
            const SizedBox(height: 5),
            Text(
              '${formatFileSize(done)} / ${formatFileSize(total)}',
              style: AppTheme.mono(size: 11),
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡片里的小号按钮：样式跟 [base] 走，只是矮一点、窄一点。
ButtonStyle _compact(ButtonStyle base) => base.copyWith(
  minimumSize: WidgetStateProperty.all(const Size(0, 30)),
  padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 12)),
  textStyle: WidgetStateProperty.all(
    const TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      fontFamily: AppTheme.fontFamily,
      fontFamilyFallback: AppTheme.fontFallback,
    ),
  ),
);
