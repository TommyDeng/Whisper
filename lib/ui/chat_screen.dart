/// 耳语 Whisper - 聊天界面
///
/// 1:1 E2EE 文字聊天。安全状态常驻显示在标题栏。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_services.dart';
import '../contact/contact.dart';
import '../files/file_send_queue.dart';
import '../files/file_share_service.dart';
import '../messaging/call_record.dart';
import '../messaging/message_codec.dart';
import '../messaging/messaging_service.dart';
import '../relay/session_client.dart';
import 'app_theme.dart';
import 'busy_action.dart';
import 'call_overlay.dart' show formatCallDuration;
import 'chat_composer.dart';
import 'chat_draft.dart';
import 'chat_images.dart';
import 'chat_text.dart';
import 'chat_time.dart';
import 'clipboard_image.dart';
import 'file_drop.dart';
import 'file_transfer_ui.dart';
import 'image_viewer.dart';
import 'safety_code_dialog.dart';

/// 聊天气泡
class ChatBubble extends StatefulWidget {
  final String? text;
  final Widget? child;
  final bool isSent;

  /// 自己发出的消息的状态；收到的消息为 null。
  final OutgoingStatus? status;

  /// 阅后即焚的消息：对方读过之后两边都会删除。
  final bool burn;

  /// 图片和视频自己就是一张卡片，外面不再套气泡。
  final bool bare;

  /// 发送时间（本机时区）。鼠标移到这一行时，写在气泡旁边空的一侧。
  final DateTime time;

  const ChatBubble({
    super.key,
    this.text,
    this.child,
    required this.isSent,
    this.status,
    this.burn = false,
    this.bare = false,
    required this.time,
  });

  @override
  State<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<ChatBubble> {
  /// 鼠标在这一行上。只有时间那几个字听它，气泡不跟着重建。
  final _hovered = ValueNotifier(false);

  @override
  void dispose() {
    _hovered.dispose();
    super.dispose();
  }

  /// 准确时间。一直占着位置，只改透明度，气泡才不会挪动。
  Widget _buildTime(BuildContext context, String clock) {
    final text = Text(
      clock,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        color: context.colors.text2,
        fontSize: 11.5,
        height: 14 / 11.5, // 和状态图标一样高
        fontFeatures: AppTheme.tabularFigures,
      ),
    );
    return ValueListenableBuilder(
      valueListenable: _hovered,
      builder: (context, hovered, child) => AnimatedOpacity(
        opacity: hovered ? 1 : 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Motion.fast,
        curve: Motion.curve,
        child: child,
      ),
      child: text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ChatBubble(:text, :child, :isSent, :status, :burn, :bare) = widget;
    final clock = formatClock(widget.time);
    final (icon, tooltip, color) = switch (status) {
      OutgoingStatus.sending => (Icons.schedule, '发送中', context.colors.text3),
      OutgoingStatus.sent => (Icons.done, '已发送', context.colors.text3),
      OutgoingStatus.delivered => (Icons.done_all, '已送达', context.colors.text2),
      OutgoingStatus.failed => (
        Icons.error_outline,
        '发送失败',
        context.colors.alertText,
      ),
      null => (Icons.done, '', context.colors.text3),
    };
    final burnMark = Tooltip(
      message: '阅后即焚：读过之后两边都会删除',
      child: Icon(
        Icons.local_fire_department_outlined,
        size: 14,
        color: context.colors.alertText,
      ),
    );
    // 读屏从整条消息上读到时间；看得见的那份不再读一遍。
    final time = ExcludeSemantics(child: _buildTime(context, clock));
    return Semantics(
      container: true,
      label: clock,
      child: MouseRegion(
        opaque: false,
        onEnter: (_) => _hovered.value = true,
        onExit: (_) => _hovered.value = false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: isSent
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          children: [
            // 自己发的：时间、阅后即焚标记和发送状态在气泡左边，贴着气泡。
            if (isSent) ...[time, const SizedBox(width: 6)],
            if (isSent && burn) ...[burnMark, const SizedBox(width: 4)],
            if (isSent && status != null) ...[
              Tooltip(
                message: tooltip,
                child: Icon(icon, size: 14, color: color),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Container(
                constraints: BoxConstraints(
                  // 宽窗口里气泡不跟着无限变宽，一行太长不好读。
                  maxWidth: math.min(
                    MediaQuery.of(context).size.width * 0.7,
                    560,
                  ),
                ),
                padding: bare
                    ? null
                    : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: bare
                    ? null
                    : BoxDecoration(
                        color: isSent
                            ? context.colors.sentBg
                            : context.colors.raised,
                        borderRadius: AppTheme.bubbleCorners(isSent: isSent),
                      ),
                child:
                    child ??
                    MessageText(
                      text ?? '',
                      style: TextStyle(
                        color: isSent
                            ? context.colors.sentText
                            : context.colors.text,
                        fontSize: 14.5,
                        height: 1.45,
                        fontWeight: FontWeight.w400,
                      ),
                      linkColor: isSent
                          ? context.colors.sentText
                          : context.colors.link,
                      selectionColor: isSent
                          ? context.colors.sentSelection
                          : null,
                      onLinkOpenFailed: () =>
                          showToast(context, '无法打开这个链接', error: true),
                    ),
              ),
            ),
            if (!isSent && burn) ...[const SizedBox(width: 6), burnMark],
            if (!isSent) ...[const SizedBox(width: 6), time],
          ],
        ),
      ),
    );
  }
}

/// 聊天记录里的一条通话记录：图标 + 文字（如“通话时长 05:23”“未接来电”）。
class CallMessageBody extends StatelessWidget {
  const CallMessageBody({
    super.key,
    required this.record,
    required this.isSent,
  });

  final CallRecord record;
  final bool isSent;

  @override
  Widget build(BuildContext context) {
    final display = callRecordDisplay(record);
    final textColor = isSent ? context.colors.sentText : context.colors.text;
    // 自己的气泡里不用红色，意思由文字说
    final iconColor = isSent
        ? context.colors.sentText
        : (display.alert ? context.colors.alertText : context.colors.text2);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(display.icon, size: 16, color: iconColor),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            display.text,
            style: TextStyle(
              color: textColor,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
        ),
      ],
    );
  }
}

/// 一条通话记录在界面上的图标、文字和是否用警示色（未接 / 失败）。纯函数，便于测试。
({IconData icon, String text, bool alert}) callRecordDisplay(
  CallRecord record,
) {
  switch (record.outcome) {
    case CallOutcome.completed:
      return (
        icon: record.outgoing ? Icons.call_made : Icons.call_received,
        text: '通话时长 ${formatCallDuration(record.duration ?? Duration.zero)}',
        alert: false,
      );
    case CallOutcome.canceled:
      return (icon: Icons.call_made, text: '已取消', alert: false);
    case CallOutcome.missed:
      return (icon: Icons.call_missed, text: '未接来电', alert: true);
    case CallOutcome.rejected:
      return (icon: Icons.call_made, text: '对方已拒接', alert: false);
    case CallOutcome.declined:
      return (icon: Icons.call_received, text: '已拒接', alert: false);
    case CallOutcome.busy:
      return (icon: Icons.call_made, text: '对方忙线中', alert: false);
    case CallOutcome.offline:
      return (icon: Icons.call_made, text: '对方不在线', alert: false);
    case CallOutcome.noAnswer:
      return (icon: Icons.call_made, text: '无人接听', alert: false);
    case CallOutcome.failed:
      return (icon: Icons.call_end, text: '通话失败', alert: true);
  }
}

/// 聊天界面
class ChatScreen extends StatefulWidget {
  final String contactName;
  final Contact contact;

  /// 下面几个参数只给测试用：正式界面走 [AppServices] 和系统对话框。
  final MessagingService? messaging;
  final FileShareService? files;
  final FileLocationPicker? filePicker;
  final Future<void> Function(String path)? revealFile;

  /// 用系统程序打开文件（播放视频）；测试时替换。
  final Future<void> Function(String path)? openFile;
  final Future<bool> Function(String path)? copyImage;

  /// 现在的时间；测试时替换。
  final DateTime Function() now;

  /// 查本地文件在不在；测试时替换。
  final Future<bool> Function(String path)? fileExists;
  final ChatDrafts? drafts;
  final PasteSource pasteSource;
  final ViewerWindow viewerWindow;

  /// 单栏时给：标题栏左边出现返回按钮。分栏时不给。
  final VoidCallback? onBack;

  /// 把收到的消息标成已读之后调用，联系人列表用它刷新未读数。
  final VoidCallback? onRead;

  /// 改了已验证标记之后调用，联系人列表跟着更新。
  final VoidCallback? onContactChanged;

  const ChatScreen({
    super.key,
    required this.contactName,
    required this.contact,
    this.messaging,
    this.files,
    this.filePicker,
    this.revealFile,
    this.openFile,
    this.copyImage,
    this.fileExists,
    this.now = DateTime.now,
    this.drafts,
    this.pasteSource = const PasteSource(),
    this.viewerWindow = const ViewerWindow(),
    this.onBack,
    this.onRead,
    this.onContactChanged,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final MessagingService _messaging =
      widget.messaging ?? AppServices.instance.messaging;
  late final FileShareService _files =
      widget.files ?? AppServices.instance.files;
  late final FileLocationPicker _picker =
      widget.filePicker ?? const DesktopFileLocationPicker();

  /// 没发出去的文字和附件，离开这个聊天也留着。
  late final ChatDraft _draft =
      (widget.drafts ?? AppServices.instance.chatDrafts).of(
        widget.contact.deviceId,
      );

  /// 各个按钮的“进行中”：固定的几个用名字取，文件消息和来传用它们的 ID 取。
  final _busy = BusyGroup();
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();

  /// 消息列表是 reverse，最新的在 offset 0；向上翻超过这个距离才显示“回到底部”。
  static const double _jumpThreshold = 240;
  bool _showJumpToBottom = false;
  StreamSubscription<String>? _messageSub;
  StreamSubscription<String>? _fileSub;
  List<ChatMessage> _messages = [];

  /// [_showUnsaved] 提前画出来、还没从库里读到的消息的 ID。
  final _early = <String>{};
  Map<String, String> _localPaths = {};

  /// 本地文件是不是不在了（路径 → 结果）。在后台查，没查完先当作在；
  /// 每张卡片只听自己那个。
  final _missing = <String, ValueNotifier<bool>>{};

  /// 开始查过的路径；等它最多等 [_checkGrace]。
  final _checked = <String, Future<void>>{};
  static const _checkGrace = Duration(milliseconds: 100);

  /// 正在查的路径，各个聊天页共用：查一个连不上的盘会占住一个系统线程，
  /// 反复打开聊天不能越占越多。
  static final _checking = <String, Future<bool>>{};
  late bool _verified = widget.contact.isVerified;
  late bool _burn = widget.contact.burnAfterRead;
  bool _dropHover = false; // 正有文件拖到窗口上方
  bool _askingRelay = false; // 正在问要不要经服务器中转
  bool _isLoading = true;
  bool _reloading = false;
  bool _reloadAgain = false;

  /// 等零点，过了就把时间行里的“今天”“昨天”重写一遍。
  Timer? _dayTimer;

  /// 时间行上次是按哪个时间写的。
  late DateTime _writtenAt = widget.now();

  String get _sessionId => widget.contact.sessionId;

  SecurityStatus get _security =>
      _verified ? SecurityStatus.verified : SecurityStatus.unverified;

  @override
  void initState() {
    super.initState();
    _messageSub = _messaging.updates.listen((sessionId) {
      if (sessionId != _sessionId) return;
      _showUnsaved();
      unawaited(_loadMessages());
    });
    _fileSub = _files.updates.listen((sessionId) {
      if (sessionId != _sessionId) return;
      // 传输状态在内存里，先刷新；本地路径是异步读库，稍后再补。
      if (mounted) setState(() {});
      unawaited(_loadLocalPaths());
      unawaited(_askQueued());
    });
    _scrollController.addListener(_onScroll);
    _watchDay();
    unawaited(_loadMessages());
    unawaited(_loadLocalPaths());
    AppServices.instance.uiFocus
      ..enterSession(_sessionId)
      ..addListener(_onFocusChanged);
    // 离开期间有文件直传不了，回来时接着问
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_askQueued()),
    );
  }

  @override
  void didUpdateWidget(ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从联系人的右键菜单里改了已验证标记
    if (widget.contact.isVerified != oldWidget.contact.isVerified) {
      _verified = widget.contact.isVerified;
    }
  }

  /// 窗口回到前台：不在的时候收到的消息这时才算读过。
  void _onFocusChanged() {
    if (!AppServices.instance.uiFocus.userIsLooking) return;
    unawaited(_loadMessages());
    // 在别的窗口里可能删了或移走了文件
    for (final path in {..._localPaths.values}) {
      unawaited(_check(path));
    }
  }

  /// 零点时更新时间行。睡眠期间定时器不走，所以最多隔一分钟就看一次；
  /// 日期没变就什么都不画。
  void _watchDay() {
    final now = widget.now();
    if (calendarDaysBetween(_writtenAt, now) != 0) {
      setState(() => _writtenAt = now);
    }
    final midnight = untilMidnight(now);
    const minute = Duration(minutes: 1);
    _dayTimer = Timer(midnight < minute ? midnight : minute, _watchDay);
  }

  void _onScroll() {
    final show =
        _scrollController.hasClients &&
        _scrollController.offset > _jumpThreshold;
    if (show != _showJumpToBottom && mounted) {
      setState(() => _showJumpToBottom = show);
    }
  }

  void _jumpToBottom() {
    if (!_scrollController.hasClients) return;
    unawaited(
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  void dispose() {
    AppServices.instance.uiFocus
      ..removeListener(_onFocusChanged)
      ..leaveSession(_sessionId);
    _dayTimer?.cancel();
    unawaited(_messageSub?.cancel());
    unawaited(_fileSub?.cancel());
    // 离开聊天时，读过的阅后即焚消息从本机删除
    unawaited(
      _messaging
          .purgeBurned(sessionId: _sessionId)
          .then<void>((_) {}, onError: (_) {}),
    );
    _scrollController.dispose();
    _busy.dispose();
    for (final missing in _missing.values) {
      missing.dispose();
    }
    _focusNode.dispose();
    super.dispose();
  }

  /// 刚按下发送的消息不等查库，下一帧就画出来。
  void _showUnsaved() {
    final unsaved = _messaging.unsavedMessages(_sessionId);
    final merged = mergeUnsaved(_messages, unsaved);
    if (!mounted || merged.length == _messages.length) return;
    _early.addAll([for (final message in unsaved) message.id]);
    setState(() => _messages = merged);
    // 翻在上面看旧消息时也要看得到刚发的
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  /// 重新读取消息。更新来得很密时合并成一次接一次，不并发读库。
  Future<void> _loadMessages() async {
    if (_reloading) {
      _reloadAgain = true;
      return;
    }
    _reloading = true;
    try {
      do {
        _reloadAgain = false;
        List<ChatMessage> messages;
        try {
          messages = await _messaging.messages(widget.contact);
        } catch (_) {
          messages = _messages;
        }
        Map<String, String> paths = _localPaths;
        try {
          paths = await _files.localPaths(_sessionId);
        } catch (_) {}
        await _checkNew(paths);
        if (!mounted) return;
        // 查库期间又按了发送：这次的结果里可能没有那几条，先留着，下一次再说。
        if (_reloadAgain) {
          messages = mergeUnsaved(
            messages,
            _messages.where((message) => _early.contains(message.id)),
          );
        } else {
          _early.clear();
        }
        setState(() {
          _messages = messages;
          _localPaths = paths;
          _isLoading = false;
        });
        // 消息已经显示在屏幕上，算读过；阅后即焚的会通知对方删除。
        // 窗口在后台或关到托盘时用户看不到，等回到前台（_onFocusChanged）再标。
        if (AppServices.instance.uiFocus.userIsLooking &&
            messages.any((message) => !message.isSent)) {
          try {
            await _messaging.markRead(widget.contact);
            widget.onRead?.call();
          } catch (_) {
            // 标记失败不影响显示，下次刷新再试
          }
          if (!mounted) return;
        }
      } while (_reloadAgain);
    } finally {
      _reloading = false;
    }
  }

  Future<void> _loadLocalPaths() async {
    Map<String, String> paths;
    try {
      paths = await _files.localPaths(_sessionId);
    } catch (_) {
      return;
    }
    await _checkNew(paths);
    if (!mounted) return;
    setState(() => _localPaths = paths);
  }

  ValueNotifier<bool> _missingOf(String path) =>
      _missing.putIfAbsent(path, () => ValueNotifier(false));

  /// 让 [paths]（消息 ID → 路径）里没查过的开始检查，最多等 [_checkGrace]。
  ///
  /// 本地磁盘很快就有结果，等一下就不会先画成“在”再跳成“不在”。休眠的外接硬盘、
  /// 连不上的网络盘可能要几十秒，不能让消息陪着等：晚到的结果只改那张卡片。
  Future<void> _checkNew(Map<String, String> paths) async {
    await Future.wait([
      for (final MapEntry(key: id, value: path) in paths.entries)
        // 新出现的消息要重新查：可能又存到了以前删掉的位置
        if (_localPaths[id] != path || !_checked.containsKey(path))
          _checked[path] = _check(path).timeout(_checkGrace, onTimeout: () {})
        else
          _checked[path]!,
    ]);
  }

  Future<void> _check(String path) async {
    final exists = await (_checking[path] ??= _exists(path).whenComplete(() {
      // 不能把 remove 的返回值交出去：那就是这个 future 自己，会一直等自己
      _checking.remove(path);
    }));
    if (mounted) _missingOf(path).value = !exists;
  }

  Future<bool> _exists(String path) async {
    try {
      return await (widget.fileExists?.call(path) ?? File(path).exists());
    } catch (_) {
      return false;
    }
  }

  // --- 发送 -----------------------------------------------------------------

  /// 回车或点发送：文字马上发，附件交给队列，互不等待。
  void _submit() {
    final draft = _draft;
    final text = draft.text.text.trim();
    if (utf8.encode(text).length > MessageCodec.maxTextBytes) {
      _toast('消息太长了（上限约 ${MessageCodec.maxTextBytes ~/ 1024} KB），请分几条发。');
      return;
    }
    if (text.isNotEmpty) {
      draft.text.clear();
      unawaited(_sendText(draft, text));
    }
    _focusNode.requestFocus();
    if (draft.attachments.isEmpty) return;
    if (_burn) {
      _toast('阅后即焚开着时不能发文件。');
      return;
    }
    unawaited(_sendAttachments(draft));
  }

  Future<void> _sendText(ChatDraft draft, String text) async {
    try {
      await _messaging.sendText(widget.contact, text, burn: _burn);
    } catch (_) {
      draft.putBackText(text);
      _toast('发送失败，请稍后再试。');
    }
  }

  Future<void> _sendAttachments(ChatDraft draft) async {
    if (_askingRelay) return;
    var items = draft.attachments;
    // 对方不在线就只能中转，先问过再从附件栏拿走：取消的话附件还在
    final viaRelay = !_messaging.peerOnline(_sessionId);
    if (viaRelay) {
      if (!await _askRelay('offline', [for (final item in items) item.size])) {
        return;
      }
      items = [
        for (final item in items)
          if (canRelay(item.size)) item,
      ];
    }
    draft.take(items);
    _files.queue.add(widget.contact, [
      for (final item in items)
        (file: File(item.path), name: item.name, size: item.size),
    ], viaRelay: viaRelay);
  }

  Future<bool> _askRelay(String reason, List<int> sizes) async {
    _askingRelay = true;
    try {
      return await confirmRelaySend(context, reason: reason, sizes: sizes);
    } finally {
      _askingRelay = false;
    }
  }

  /// 队列里有直传不了的文件，就问要不要改走中转；一批只问一次。
  /// 不同意或太大的放回附件栏。
  Future<void> _askQueued() async {
    while (mounted && !_askingRelay) {
      final items = _files.queue.ask(_sessionId);
      if (items.isEmpty) return;
      var relay = const <QueuedFile>[];
      try {
        final agreed = await _askRelay(items.first.confirmReason ?? 'offline', [
          for (final item in items) item.size,
        ]);
        if (agreed) {
          relay = [
            for (final item in items)
              if (canRelay(item.size)) item,
          ];
        }
      } finally {
        final back = _files.queue.answer(items, relay: relay);
        if (back.isNotEmpty) {
          _draft.putBack([
            for (final item in back)
              DraftAttachment(path: item.file.path, size: item.size),
          ]);
        }
      }
    }
  }

  // --- 添加附件和粘贴 -----------------------------------------------------------

  Future<void> _pickFiles() async {
    final draft = _draft;
    final List<String> paths;
    try {
      paths = await _picker.pickSources();
    } catch (_) {
      _toast('无法打开文件选择框。');
      return;
    }
    await _addFiles(draft, paths);
  }

  /// 放进附件栏，没放进去的说明原因。
  Future<void> _addFiles(
    ChatDraft draft,
    List<String> paths, {
    bool pasted = false,
  }) async {
    if (paths.isEmpty) return;
    final result = await draft.addPaths(paths, pasted: pasted);
    final problems = [
      if (result.folders > 0) '不能发送文件夹',
      if (result.unreadable > 0) '${result.unreadable} 个文件读不到',
      if (result.overflow > 0)
        '一次最多 $kMaxAttachments 个，有 ${result.overflow} 个没加进来',
    ];
    if (problems.isNotEmpty) _toast('${problems.join('；')}。');
    if (mounted && result.added > 0) _focusNode.requestFocus();
  }

  void _onFilesDropped(List<String> paths) {
    if (_burn) {
      _toast('阅后即焚开着时不能发文件。');
      return;
    }
    unawaited(_addFiles(_draft, paths));
  }

  /// Ctrl+V、Shift+Insert 和右键粘贴：文件和图片进附件栏，文字插到光标处。
  Future<void> _paste() async {
    final draft = _draft;
    final done = Completer<void>();
    try {
      final content = await readPaste(
        widget.pasteSource,
        // 大截图要读一会儿：让回形针转圈
        beforeImage: () {
          if (mounted) unawaited(_busy.of('attach').run(() => done.future));
        },
      );
      await _addPasted(draft, content);
    } finally {
      done.complete();
    }
  }

  Future<void> _addPasted(ChatDraft draft, PastedContent? content) async {
    switch (content) {
      case null:
        return;
      case PastedText(:final text):
        insertAtCursor(draft, mounted ? _focusNode : null, text);
      case PastedFiles() || PastedImage() when _burn:
        _toast('阅后即焚开着时不能发文件。');
      case PastedFiles(:final paths):
        await _addFiles(draft, paths);
      case PastedImage(:final image):
        try {
          // 存到应用自己的图片目录：放系统临时目录的话重启后气泡里的图就没了。
          final file = await writeClipboardImageToTemp(
            image: image,
            directory: await AppServices.instance.chatImages.directory(),
          );
          await _addFiles(draft, [file.path], pasted: true);
        } catch (_) {
          _toast('粘贴图片失败。');
        }
    }
  }

  // --- 接收、保存和打开 ----------------------------------------------------------

  /// 选保存位置；取消、打不开对话框或位置不能用时返回 null。
  Future<File?> _pickTarget(String suggestedName, {String? source}) async {
    final String? path;
    try {
      path = await _picker.pickSavePath(suggestedName: suggestedName);
    } catch (_) {
      _toast('无法打开保存对话框。');
      return null;
    }
    if (!mounted || path == null || path.isEmpty) return null;
    final target = File(path);
    if (source != null && _sameFile(target, source)) return target;
    try {
      if (await target.exists()) {
        if (!mounted) return null;
        final overwrite = await confirmOverwrite(
          context,
          p.basename(target.path),
        );
        if (!mounted || !overwrite) return null;
      }
    } on FileSystemException {
      _toast('无法访问所选的保存位置。');
      return null;
    }
    return target;
  }

  static bool _sameFile(File target, String source) =>
      p.equals(target.absolute.path, File(source).absolute.path);

  Future<void> _acceptIncoming(FileTransferState state) async {
    final target = await _pickTarget(state.name);
    // 不等传完：之后的进度由卡片自己显示
    if (target != null) unawaited(_files.acceptIncoming(state.id, target));
  }

  Future<void> _download(ChatMessage message) async {
    final offer = message.file;
    if (offer == null) return;
    final target = await _pickTarget(offer.safeName);
    if (target == null) return;
    final running = _files.downloadState(message.id);
    if (running != null && !running.failed) return;
    unawaited(_files.download(widget.contact, message, target));
  }

  Future<void> _reveal(String path) async {
    final reveal = widget.revealFile ?? revealFileInFolder;
    try {
      await reveal(path);
    } catch (_) {
      _toast('无法打开所在位置。');
      unawaited(_check(path));
    }
  }

  Future<void> _openFile(String path) async {
    final open = widget.openFile ?? openFileWithSystem;
    try {
      await open(path);
    } catch (_) {
      _toast('无法打开这个文件。');
      unawaited(_check(path));
    }
  }

  Future<void> _copyImage(String path) async {
    final copy = widget.copyImage ?? copyImageFileToClipboard;
    final ok = await copy(path);
    if (ok) {
      _toast('已复制图片', error: false);
    } else {
      _toast('复制图片失败。');
    }
  }

  Future<void> _saveImage(String path, String name) async {
    final target = await _pickTarget(name, source: path);
    if (target == null) return;
    try {
      if (!_sameFile(target, path)) await File(path).copy(target.path);
    } on FileSystemException {
      _toast('保存图片失败。');
      return;
    }
    _toast('已保存图片', error: false);
  }

  /// 看大图；← → 能翻到这个聊天里其它已经在本机的图片。
  void _viewImage(String messageId, Rect origin, Object token) {
    final images = <ViewerImage>[
      for (final message in _messages)
        if (message.file case final file? when isImageFileName(file.safeName))
          if (_localPaths[message.id] case final path?
              when !_missingOf(path).value)
            ViewerImage(id: message.id, path: path, name: file.safeName),
    ];
    final initial = images.indexWhere((image) => image.id == messageId);
    if (initial < 0) return;
    unawaited(
      showImageViewer(
        context,
        images: images,
        initial: initial,
        busyOf: (image) => _busy.of(image.id),
        onCopy: (image) => _copyImage(image.path),
        onSave: (image) => _saveImage(image.path, image.name),
        origin: origin,
        token: token,
        window: widget.viewerWindow,
      ),
    );
  }

  void _toast(String text, {bool error = true}) {
    if (mounted) showToast(context, text, error: error);
  }

  Future<void> _showSafetyCode() async {
    final contact = widget.contact.copyWith(isVerified: _verified);
    final verified = await showSafetyCodeDialog(
      context,
      contact,
      save: (verified) =>
          ContactStore.updateContactVerification(contact.deviceId, verified),
    );
    if (verified == null || !mounted) return;
    setState(() => _verified = verified);
    widget.onContactChanged?.call();
  }

  Future<void> _toggleBurn() async {
    final enabled = !_burn;
    await ContactStore.updateContactBurnAfterRead(
      widget.contact.deviceId,
      enabled,
    );
    if (!mounted) return;
    setState(() => _burn = enabled);
    _toast(
      enabled ? '阅后即焚已开启：之后你发出的消息，对方读过后两边都会删除。' : '阅后即焚已关闭。已经发出的阅后即焚消息不受影响。',
      error: false,
    );
  }

  String get _linkText {
    switch (_messaging.linkState(_sessionId)) {
      case SessionLinkState.connected:
        return _messaging.peerOnline(_sessionId)
            ? '对方在线'
            : '对方不在线，消息会在 7 天内等对方上线';
      case SessionLinkState.connecting:
        return '正在连接…';
      case SessionLinkState.disconnected:
        return '未连接，消息会在连上后发出';
      case SessionLinkState.unregistered:
        return '中继不认这个会话，请和对方重新配对';
    }
  }

  Future<void> _startCall() async {
    try {
      await AppServices.instance.calls.start(widget.contact);
    } on StateError {
      _toast('已有一通通话在进行', error: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final uploads = _files.uploads(_sessionId);
    final incoming = _files.incoming(_sessionId);
    return Scaffold(
      backgroundColor: context.colors.bg,
      body: FileDropTarget(
        onHover: (hover) {
          if (!mounted || hover == _dropHover) return;
          setState(() => _dropHover = hover);
        },
        onFiles: _onFilesDropped,
        child: Stack(
          children: [
            _buildBody(uploads, incoming),
            if (_dropHover) Positioned.fill(child: _buildDropHint()),
          ],
        ),
      ),
    );
  }

  Widget _buildDropHint() {
    return IgnorePointer(
      child: Container(
        margin: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.colors.overlay,
          borderRadius: AppTheme.cardCorners,
          border: Border.all(color: context.colors.text2, width: 2),
        ),
        alignment: Alignment.center,
        child: Text(
          _burn ? '阅后即焚开着时不能发文件' : '松手添加',
          style: TextStyle(
            color: _burn ? context.colors.amber : context.colors.text,
            fontSize: 16,
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    List<FileTransferState> uploads,
    List<FileTransferState> incoming,
  ) {
    final queued = _files.queue.waiting(_sessionId);
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        return Column(
          children: [
            _buildHeader(),
            Expanded(child: _buildMessages()),
            if (uploads.isNotEmpty || incoming.isNotEmpty || queued.isNotEmpty)
              // 排队的文件多了就在里面滚动，不把聊天内容挤没
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.min(240, height * 0.3),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final state in incoming) _buildIncoming(state),
                      for (final state in uploads)
                        FileUploadTile(
                          key: ValueKey('upload-${state.id}'),
                          name: state.name,
                          progress: state.progress,
                          total: state.total,
                          error: state.error,
                          isDirect: state.isDirect,
                          onCancel: () => _files.cancel(state.id),
                        ),
                      for (final item in queued)
                        FileQueuedTile(
                          key: ValueKey('queued-${item.id}'),
                          name: item.name,
                          needsConfirm: item.confirmReason != null,
                          waitingForPeer: item.waitingForPeer,
                          onCancel: () => _files.cancel(item.id),
                        ),
                    ],
                  ),
                ),
              ),
            ChatComposer(
              draft: _draft,
              focusNode: _focusNode,
              burn: _burn,
              attachBusy: _busy.of('attach'),
              maxHeight: height * 0.5,
              onAttach: _pickFiles,
              onSubmit: _submit,
              onPaste: () => unawaited(_paste()),
            ),
          ],
        );
      },
    );
  }

  Widget _buildIncoming(FileTransferState state) {
    return BusyAction(
      key: ValueKey('incoming-${state.id}'),
      controller: _busy.of(state.id),
      system: true,
      onRun: state.needsAccept ? () => _acceptIncoming(state) : null,
      builder: (context, onAccept, busy) => FileIncomingTile(
        name: state.name,
        size: state.total,
        progress: state.progress,
        total: state.total,
        error: state.error,
        needsAccept: state.needsAccept,
        busy: busy,
        onAccept: onAccept,
        onDecline: state.needsAccept
            ? () => _files.declineIncoming(state.id)
            : null,
        onCancel: state.needsAccept ? null : () => _files.cancel(state.id),
      ),
    );
  }

  Widget _buildHeader() {
    final online = _messaging.peerOnline(_sessionId);
    return Container(
      height: 64,
      padding: const EdgeInsets.only(left: 8, right: 12),
      decoration: BoxDecoration(
        color: context.colors.panel,
        border: Border(bottom: BorderSide(color: context.colors.divider)),
      ),
      child: Row(
        children: [
          if (widget.onBack != null) ...[
            TermIconButton(
              tooltip: '返回',
              icon: Icons.arrow_back,
              onPressed: widget.onBack,
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: '查看安全码',
                child: Pressable(
                  onPressed: () =>
                      unawaited(_busy.of('safety').run(_showSafetyCode)),
                  scale: Motion.widePressedScale,
                  builder: (context, states) => Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: states.contains(WidgetState.hovered)
                          ? context.colors.hoverTint
                          : null,
                      borderRadius: AppTheme.corners,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ContactMark(name: widget.contactName, online: online),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      widget.contactName,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: context.colors.text,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  SecurityIcon(status: _security, size: 14),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${_verified ? '已验证' : '未验证'} · $_linkText',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _verified
                                      ? context.colors.text2
                                      : context.colors.amber,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          TermIconButton(
            tooltip: '语音通话',
            icon: Icons.call_outlined,
            onPressed: () => unawaited(_busy.of('call').run(_startCall)),
          ),
          const SizedBox(width: 4),
          TermIconButton(
            tooltip: _burn ? '关闭阅后即焚' : '开启阅后即焚',
            icon: _burn
                ? Icons.local_fire_department
                : Icons.local_fire_department_outlined,
            color: _burn ? context.colors.alertText : null,
            onPressed: () => unawaited(_busy.of('burn').run(_toggleBurn)),
          ),
        ],
      ),
    );
  }

  Widget _buildMessages() {
    if (_isLoading && _messages.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 32, color: context.colors.text2),
            const SizedBox(height: 12),
            Text(
              '暂无消息',
              style: TextStyle(
                color: context.colors.text,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '消息端到端加密，只有你们两人能看到',
              style: TextStyle(color: context.colors.text2, fontSize: 12.5),
            ),
          ],
        ),
      );
    }
    final now = _writtenAt = widget.now();
    return Stack(
      children: [
        ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          reverse: true,
          itemCount: _messages.length,
          // 来了新消息，已有的气泡只挪位置，不重新建
          findChildIndexCallback: (key) {
            final id = (key as ValueKey<String>).value;
            final index = _messages.lastIndexWhere((m) => m.id == id);
            return index < 0 ? null : _messages.length - 1 - index;
          },
          itemBuilder: (context, index) {
            final position = _messages.length - 1 - index;
            final message = _messages[position];
            final previous = position == 0 ? null : _messages[position - 1];
            final time = _timeOf(message);
            final timeLine = needsTimeLine(
              previous == null ? null : _timeOf(previous),
              time,
            );
            return Padding(
              key: ValueKey(message.id),
              padding: EdgeInsets.only(
                top: previous == null
                    ? 0
                    : timeLine
                    ? 16
                    // 同一个人连着发的挨近一点
                    : previous.isSent == message.isSent
                    ? 4
                    : 12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (timeLine) _buildTimeLine(formatTimeLine(time, now)),
                  _buildMessage(message),
                ],
              ),
            );
          },
        ),
        if (_showJumpToBottom)
          Positioned(
            right: 16,
            bottom: 12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: context.colors.popupShadow,
              ),
              child: RoundIconButton(
                tooltip: '回到底部',
                icon: Icons.keyboard_arrow_down,
                size: 40,
                hitSize: 40,
                iconSize: 24,
                background: context.colors.raised,
                foreground: context.colors.text,
                onPressed: _jumpToBottom,
              ),
            ),
          ),
      ],
    );
  }

  /// 消息的发送时间，本机时区。
  static DateTime _timeOf(ChatMessage message) =>
      DateTime.fromMillisecondsSinceEpoch(message.timestamp);

  Widget _buildTimeLine(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: context.colors.text2,
          fontSize: 12,
          fontFeatures: AppTheme.tabularFigures,
        ),
      ),
    );
  }

  Widget _buildMessage(ChatMessage message) {
    final call = message.call;
    if (call != null) {
      return ChatBubble(
        isSent: call.outgoing,
        time: _timeOf(message),
        child: CallMessageBody(record: call, isSent: call.outgoing),
      );
    }
    if (message.file != null) return _buildFileItem(message);
    return ChatBubble(
      text: message.text ?? '（这条消息无法解密）',
      isSent: message.isSent,
      status: message.status,
      burn: message.burn,
      time: _timeOf(message),
    );
  }

  Widget _buildFileItem(ChatMessage message) {
    final file = message.file!;
    final path = _localPaths[message.id];
    final download = _files.downloadState(message.id);
    final busy = _busy.of(message.id);
    // 点了要调系统接口的都走这里：立刻显示进行中，没结束再点无效
    VoidCallback run(Future<void> Function() action) =>
        () => unawaited(busy.run(action, system: true));
    return ListenableBuilder(
      listenable: Listenable.merge([busy, if (path != null) _missingOf(path)]),
      builder: (context, _) {
        final missing = path != null && _missingOf(path).value;
        return ChatBubble(
          isSent: message.isSent,
          status: message.status,
          burn: message.burn,
          time: _timeOf(message),
          bare:
              path != null &&
              !missing &&
              download == null &&
              (isImageFileName(file.safeName) ||
                  isVideoFileName(file.safeName)),
          child: FileMessageBody(
            name: file.safeName,
            size: file.size,
            isSent: message.isSent,
            isDirect: file.isDirect,
            localPath: path,
            localMissing: missing,
            downloadProgress: download?.progress,
            downloadTotal: download?.total,
            downloadError: download?.error,
            busy: busy.showing,
            onDownload:
                message.isSent ||
                    path != null ||
                    download != null ||
                    file.isDirect
                ? null
                : run(() => _download(message)),
            onCancelDownload: download != null && !download.failed
                ? () => _files.cancel(download.id)
                : null,
            onRetry: download != null && download.failed
                ? run(() => _download(message))
                : null,
            onDismiss: download != null && download.failed
                ? () => _files.cancel(download.id)
                : null,
            onReveal: path != null && !missing
                ? run(() => _reveal(path))
                : null,
            onViewImage: path == null
                ? null
                : (rect, token) => _viewImage(message.id, rect, token),
            onCopyImage: path != null ? run(() => _copyImage(path)) : null,
            onSaveImage: path != null
                ? run(() => _saveImage(path, file.safeName))
                : null,
            onOpen: path != null && !missing
                ? run(() => _openFile(path))
                : null,
          ),
        );
      },
    );
  }
}
