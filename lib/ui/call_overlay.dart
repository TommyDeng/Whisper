/// 通话界面：有通话时在窗口顶部显示一条不挡住聊天的栏，来电是横幅。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../app_services.dart';
import '../call/call_audio.dart';
import '../call/call_service.dart';
import '../call/call_sound.dart';
import '../call/message_sound.dart';
import '../messaging/call_record.dart';
import '../voice/ice_strategy.dart';
import 'app_theme.dart';

/// 包在应用最外层（MaterialApp.builder），监听通话状态和来信提示音。
class CallHost extends StatefulWidget {
  const CallHost({super.key, required this.child});

  final Widget child;

  @override
  State<CallHost> createState() => _CallHostState();
}

class _CallHostState extends State<CallHost> with WidgetsBindingObserver {
  final _services = AppServices.instance;
  late CallSnapshot _snapshot = _services.calls.snapshot;
  StreamSubscription<CallSnapshot>? _changes;
  StreamSubscription<IcePathType?>? _paths;
  StreamSubscription<double>? _levels;
  StreamSubscription<RTCVideoRenderer?>? _renderers;
  StreamSubscription<RTCVideoRenderer?>? _localRenderers;
  StreamSubscription<CallAudioStats>? _audioStatsSub;
  StreamSubscription<({String sessionId, String msgId, bool isFile})>?
  _incomingChat;
  StreamSubscription<String>? _incomingFiles;
  final _sounds = CallSound();
  final _messageSound = MessageSound();
  Timer? _ticker;
  Timer? _autoDismiss;

  /// 已经写进聊天记录的那通通话的 callId，用来每通只记一条。
  String? _recordedCallId;
  IcePathType? _path;
  double _micLevel = 0;
  RTCVideoRenderer? _remoteRenderer;
  RTCVideoRenderer? _localRenderer;
  CallAudioStats _audioStats = const CallAudioStats();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _changes = _services.calls.changes.listen(_onChange);
    _paths = _services.callPaths.listen((path) {
      if (mounted) setState(() => _path = path);
    });
    _levels = _services.callMicLevels.listen((level) {
      if (mounted) setState(() => _micLevel = level);
    });
    _renderers = _services.callRemoteRenderers.listen((renderer) {
      if (mounted) setState(() => _remoteRenderer = renderer);
    });
    _localRenderers = _services.callLocalRenderers.listen((renderer) {
      if (mounted) setState(() => _localRenderer = renderer);
    });
    _audioStatsSub = _services.callAudioStats.listen((stats) {
      if (mounted) setState(() => _audioStats = stats);
    });
    _incomingChat = _services.messaging.incomingChat.listen((event) {
      _onIncoming(event.sessionId);
    });
    _incomingFiles = _services.files.incomingArrivals.listen(_onIncoming);
    unawaited(_sounds.sync(_snapshot.phase));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    _paths?.cancel();
    _levels?.cancel();
    _renderers?.cancel();
    _localRenderers?.cancel();
    _audioStatsSub?.cancel();
    _incomingChat?.cancel();
    _incomingFiles?.cancel();
    _ticker?.cancel();
    _autoDismiss?.cancel();
    unawaited(_sounds.dispose());
    unawaited(_messageSound.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _services.uiFocus.windowFocused = state == AppLifecycleState.resumed;
  }

  void _onIncoming(String sessionId) {
    _maybeChime(sessionId);
    unawaited(_services.window.flashIfNeeded());
  }

  void _maybeChime(String sessionId) {
    final focus = _services.uiFocus;
    if (shouldPlayMessageSound(
      fromSelf: false,
      sessionId: sessionId,
      visibleSessionId: focus.visibleSessionId,
      windowFocused: focus.windowFocused,
      callPhase: _services.calls.snapshot.phase,
    )) {
      unawaited(_messageSound.chime());
    }
  }

  void _onChange(CallSnapshot snapshot) {
    if (!mounted) return;
    // 来电和新消息一样要闪任务栏和托盘：窗口在后台或关到托盘时，光靠铃声容易漏。
    if (snapshot.phase == CallPhase.incoming &&
        _snapshot.phase != CallPhase.incoming) {
      unawaited(_services.window.flashIfNeeded());
    }
    setState(() {
      _snapshot = snapshot;
      if (snapshot.phase == CallPhase.idle ||
          snapshot.phase == CallPhase.incoming) {
        _micLevel = 0;
      }
    });
    unawaited(_sounds.sync(snapshot.phase));

    // 通话中每秒刷新一次时长
    if (snapshot.phase == CallPhase.active) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }

    // 结束原因显示几秒后自动收起
    _autoDismiss?.cancel();
    _autoDismiss = null;
    if (snapshot.phase == CallPhase.ended) {
      _recordCall(snapshot);
      final callId = snapshot.callId;
      _autoDismiss = Timer(const Duration(seconds: 3), () {
        final current = _services.calls.snapshot;
        if (current.phase == CallPhase.ended && current.callId == callId) {
          _services.calls.dismiss();
        }
      });
    }
  }

  /// 通话结束时把结果写进聊天记录（本地）。每通只记一条。
  void _recordCall(CallSnapshot snapshot) {
    final callId = snapshot.callId;
    final contact = snapshot.contact;
    if (callId == null || contact == null || callId == _recordedCallId) return;
    final record = _callRecordFor(snapshot);
    if (record == null) return;
    _recordedCallId = callId;
    unawaited(_services.messaging.recordCall(contact, record));
  }

  CallRecord? _callRecordFor(CallSnapshot snapshot) {
    final outgoing = snapshot.isOutgoing;
    final connectedAt = snapshot.connectedAt;
    switch (snapshot.endReason) {
      case CallEndReason.hangup:
      case CallEndReason.remoteHangup:
        if (connectedAt != null) {
          return CallRecord(
            outgoing: outgoing,
            outcome: CallOutcome.completed,
            duration: DateTime.now().difference(connectedAt),
          );
        }
        // 没接通就挂了：自己呼出算取消，来电算未接。
        return CallRecord(
          outgoing: outgoing,
          outcome: outgoing ? CallOutcome.canceled : CallOutcome.missed,
        );
      case CallEndReason.rejected:
        return CallRecord(outgoing: outgoing, outcome: CallOutcome.rejected);
      case CallEndReason.declined:
        return CallRecord(outgoing: outgoing, outcome: CallOutcome.declined);
      case CallEndReason.busy:
        return CallRecord(outgoing: outgoing, outcome: CallOutcome.busy);
      case CallEndReason.offline:
        return CallRecord(outgoing: outgoing, outcome: CallOutcome.offline);
      case CallEndReason.timeout:
        return CallRecord(outgoing: outgoing, outcome: CallOutcome.noAnswer);
      case CallEndReason.missed:
        return const CallRecord(outgoing: false, outcome: CallOutcome.missed);
      case CallEndReason.failed:
        return CallRecord(outgoing: outgoing, outcome: CallOutcome.failed);
      case null:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return CallShell(
      calls: _services.calls,
      snapshot: _snapshot,
      path: _path,
      micLevel: _micLevel,
      audioStats: _audioStats,
      remoteRenderer: _remoteRenderer,
      localRenderer: _localRenderer,
      child: widget.child,
    );
  }
}

/// 通话条要不要露出来。自己挂断或拒接的立刻收起；对方那边造成的结束
/// （拒接、占线、不在线、断线）留着，让用户看见原因。
bool callBarVisible(CallSnapshot snapshot) => switch (snapshot.phase) {
  CallPhase.idle => false,
  CallPhase.ended =>
    snapshot.endReason != CallEndReason.hangup &&
        snapshot.endReason != CallEndReason.declined,
  _ => true,
};

/// 上面是可以滑入滑出的通话条，下面是整个应用。
///
/// 有没有通话，控件树的形状都一样，所以来电、接通、结束都不会重建 [child]：
/// 打到一半的字、光标和滚动位置不变。
class CallShell extends StatefulWidget {
  const CallShell({
    super.key,
    required this.calls,
    required this.snapshot,
    required this.child,
    this.path,
    this.micLevel = 0,
    this.audioStats = const CallAudioStats(),
    this.remoteRenderer,
    this.localRenderer,
  });

  final CallService calls;
  final CallSnapshot snapshot;
  final Widget child;
  final IcePathType? path;
  final double micLevel;
  final CallAudioStats audioStats;

  /// 播放远端声音、挂本端麦克风用的隐藏渲染器。
  final RTCVideoRenderer? remoteRenderer;
  final RTCVideoRenderer? localRenderer;

  @override
  State<CallShell> createState() => _CallShellState();
}

class _CallShellState extends State<CallShell>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
    vsync: this,
    duration: Motion.medium,
    value: callBarVisible(widget.snapshot) ? 1 : 0,
  );
  late final _curve = CurvedAnimation(
    parent: _slide,
    curve: Motion.curve,
    reverseCurve: Motion.curve.flipped,
  );

  /// 只用来判断焦点在不在通话条里。
  final _barFocus = FocusNode(
    debugLabel: 'CallBar',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// 音量面板浮在页面上面，不在通话条的子树里，单独记它的焦点。
  final _panelFocus = FocusNode(
    debugLabel: 'CallVolumePanel',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _volumeButtonFocus = FocusNode(debugLabel: 'CallVolumeButton');

  /// 让音量面板贴在“音量”按钮下面。
  final _volumeLink = LayerLink();

  bool get _focusInside => _barFocus.hasFocus || _panelFocus.hasFocus;

  /// 通话条以外最后一个有焦点的控件；收起时焦点在通话条里就还给它。
  FocusNode? _focusOutside;

  late final _focusActions = <Type, Action<Intent>>{
    NextFocusIntent: _NextFocus(() => _crossFocus(forward: true)),
    PreviousFocusIntent: _PreviousFocus(() => _crossFocus(forward: false)),
  };

  /// 收起的过程中通话已经没了，条上继续显示收起前最后的样子。
  late CallSnapshot _shown = widget.snapshot;
  bool _showDetails = false;
  bool _showVolume = false;

  void _toggleVolume() =>
      _showVolume ? _closeVolume() : setState(() => _showVolume = true);

  void _closeVolume() {
    if (!_showVolume) return;
    if (_panelFocus.hasFocus) _returnFocus();
    setState(() => _showVolume = false);
  }

  @override
  void initState() {
    super.initState();
    _slide.addStatusListener(_onSlideStatus);
    FocusManager.instance.addListener(_onFocusMoved);
  }

  void _onSlideStatus(AnimationStatus status) {
    // 收完了，把通话条从树上拿掉
    if (status.isDismissed) setState(() {});
  }

  void _onFocusMoved() {
    if (!_focusInside) _focusOutside = FocusManager.instance.primaryFocus;
  }

  void _returnFocus() {
    final node = _focusOutside;
    if (!_focusInside || node == null) return;
    // 等这一帧画完：通话条先变成不可聚焦，之后再要焦点才不会被它顶掉。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (node.context?.mounted ?? false) node.requestFocus();
    });
  }

  /// Tab / Shift+Tab 走到页面或通话条的边上时，换到另一边。
  ///
  /// 通话条在导航器外面，而导航器里的 Tab 是闭环，不接管就永远走不到通话条。
  /// 返回 false 表示不在边上，按平常的顺序走。
  bool _crossFocus({required bool forward}) {
    final current = FocusManager.instance.primaryFocus;
    if (current == null || !callBarVisible(widget.snapshot)) return false;
    // 通话条的按钮都在一行里，从左到右；打开的音量面板接在“音量”按钮后面。
    final buttons = _barFocus.traversalDescendants.toList()
      ..sort((a, b) => a.rect.left.compareTo(b.rect.left));
    if (buttons.isEmpty) return false;
    final panel = _panelFocus.traversalDescendants.toList()
      ..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
    buttons.insertAll(buttons.indexOf(_volumeButtonFocus) + 1, panel);

    final inBar = _focusInside;
    if (inBar && current != (forward ? buttons.last : buttons.first)) {
      final index = buttons.indexOf(current);
      if (index < 0) return false;
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
        buttons[index + (forward ? 1 : -1)],
      );
      return true;
    }
    final page = (inBar ? _focusOutside : current)?.nearestScope;
    final pageContext = page?.context;
    if (page == null || pageContext == null || !pageContext.mounted) {
      return false;
    }
    final policy = FocusTraversalGroup.of(pageContext);
    // 进页面时从头（倒着走就从尾）开始，否则会在输入框和通话条之间来回。
    final FocusNode? target;
    if (inBar) {
      target = forward
          ? policy.findFirstFocus(page, ignoreCurrentFocus: true)
          : policy.findLastFocus(page, ignoreCurrentFocus: true);
    } else {
      final edge = forward
          ? policy.findLastFocus(page, ignoreCurrentFocus: true)
          : policy.findFirstFocus(page, ignoreCurrentFocus: true);
      if (edge != current) return false;
      target = forward ? buttons.first : buttons.last;
    }
    if (target == null) return false;
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(target);
    return true;
  }

  @override
  void didUpdateWidget(CallShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final visible = callBarVisible(widget.snapshot);
    if (visible) {
      if (widget.snapshot.callId != _shown.callId) _showDetails = false;
      if (widget.snapshot.callId != _shown.callId ||
          !_canAdjustVolume(widget.snapshot)) {
        if (_panelFocus.hasFocus) _returnFocus();
        _showVolume = false;
      }
      _shown = widget.snapshot;
      // 从第一步开始放，不从 0 开始：点下去的下一帧就要看得见。
      if (!_slide.isForwardOrCompleted) {
        _slide.forward(from: math.max(_slide.value, 0.08));
      }
    } else if (_slide.isForwardOrCompleted) {
      _returnFocus();
      _showVolume = false;
      _slide.reverse();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusMoved);
    _curve.dispose();
    _slide.dispose();
    _barFocus.dispose();
    _panelFocus.dispose();
    _volumeButtonFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = callBarVisible(widget.snapshot);
    return Actions(
      actions: _focusActions,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizeTransition(
                sizeFactor: _curve,
                alignment: Alignment.bottomCenter,
                child: _bar(visible),
              ),
              Expanded(child: widget.child),
            ],
          ),
          if (visible && _showVolume) _volumePanel(),
          _hiddenRenderer(widget.remoteRenderer, left: 0),
          _hiddenRenderer(widget.localRenderer, left: 1),
        ],
      ),
    );
  }

  Widget _bar(bool visible) {
    if (!visible && _slide.isDismissed) return const SizedBox.shrink();
    // 点通话条不算点在输入框外面，否则一接听、一挂断输入框就丢焦点。
    return TextFieldTapRegion(
      child: Focus(
        focusNode: _barFocus,
        includeSemantics: false,
        onKeyEvent: _closeOnEscape,
        descendantsAreFocusable: visible,
        child: IgnorePointer(
          ignoring: !visible,
          child: CallBar(
            calls: widget.calls,
            snapshot: _shown,
            path: widget.path,
            audioStats: widget.audioStats,
            showDetails: _showDetails,
            onToggleDetails: () => setState(() => _showDetails = !_showDetails),
            onToggleVolume: _toggleVolume,
            volumeFocusNode: _volumeButtonFocus,
            volumeLink: _volumeLink,
          ),
        ),
      ),
    );
  }

  Widget _volumePanel() {
    return Positioned(
      width: CallVolumePanel.width,
      child: CompositedTransformFollower(
        link: _volumeLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.topRight,
        offset: const Offset(0, 8),
        // 点面板不算点在输入框外面，和通话条一样。
        child: TextFieldTapRegion(
          child: TapRegion(
            groupId: CallVolumePanel,
            onTapOutside: (_) => _closeVolume(),
            child: Focus(
              focusNode: _panelFocus,
              includeSemantics: false,
              onKeyEvent: _closeOnEscape,
              child: CallVolumePanel(
                calls: widget.calls,
                snapshot: widget.snapshot,
                micLevel: widget.micLevel,
                peerLevel: widget.audioStats.remoteLevel ?? 0,
              ),
            ),
          ),
        ),
      ),
    );
  }

  KeyEventResult _closeOnEscape(FocusNode node, KeyEvent event) {
    if (!_showVolume ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _closeVolume();
    return KeyEventResult.handled;
  }

  Widget _hiddenRenderer(RTCVideoRenderer? renderer, {required double left}) {
    return Positioned(
      left: left,
      top: 0,
      width: 1,
      height: 1,
      child: IgnorePointer(
        child: renderer == null
            ? const SizedBox.shrink()
            : RTCVideoView(renderer),
      ),
    );
  }
}

class _NextFocus extends NextFocusAction {
  _NextFocus(this.cross);

  final bool Function() cross;

  @override
  bool invoke(NextFocusIntent intent) => cross() || super.invoke(intent);
}

class _PreviousFocus extends PreviousFocusAction {
  _PreviousFocus(this.cross);

  final bool Function() cross;

  @override
  bool invoke(PreviousFocusIntent intent) => cross() || super.invoke(intent);
}

/// 窗口顶部的通话条：状态、计时、音量和挂断；来电则是接听/拒接横幅。
class CallBar extends StatelessWidget {
  const CallBar({
    super.key,
    required this.calls,
    required this.snapshot,
    required this.path,
    this.audioStats = const CallAudioStats(),
    this.showDetails = false,
    this.onToggleDetails,
    this.onToggleVolume,
    this.volumeFocusNode,
    this.volumeLink,
    this.now,
  });

  final CallService calls;
  final CallSnapshot snapshot;
  final IcePathType? path;

  /// 收发字节、电平和播放设备，展开“详情”才显示，供两端对照。
  final CallAudioStats audioStats;

  /// “详情”是否展开。
  final bool showDetails;
  final VoidCallback? onToggleDetails;

  /// 打开或收起音量面板。面板由 [CallShell] 画在 [volumeLink] 标出的按钮下面。
  final VoidCallback? onToggleVolume;
  final FocusNode? volumeFocusNode;
  final LayerLink? volumeLink;

  /// 用来算通话时长；为空则取当前时间。测试可传入固定值。
  final DateTime? now;

  /// 窄于这个宽度线路就写得短一点，把地方让给名字和状态。
  static const _roomyWidth = 560.0;

  @override
  Widget build(BuildContext context) {
    final name = snapshot.contact?.name ?? '';
    final displayName = name.isEmpty ? '未命名联系人' : name;
    final status = callStatusText(snapshot, now ?? DateTime.now());
    final active = snapshot.phase == CallPhase.active;
    final showStats =
        active ||
        snapshot.phase == CallPhase.connecting ||
        snapshot.phase == CallPhase.outgoing;
    final hasPath = active && path != null;
    final roomy = MediaQuery.sizeOf(context).width >= _roomyWidth;
    return Material(
      color: context.colors.panel,
      child: SafeArea(
        bottom: false,
        child: Container(
          width: double.infinity,
          // 来电、接通、结束一样高，状态一变聊天区不会被顶一下。
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.colors.divider)),
          ),
          child: Row(
            children: [
              ContactMark(name: displayName),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: TextStyle(
                        color: context.colors.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                    // 有没有“详情”都占一样高，名字不会上下跳
                    SizedBox(
                      height: 28,
                      child: Row(
                        children: [
                          Flexible(
                            // 地方不够时先省略线路，通话时长要一直看得全
                            flex: hasPath ? 0 : 1,
                            child: Text(
                              status,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: TextStyle(
                                // 重新连接时提醒一下，其余状态都是普通说明
                                color: snapshot.reconnecting && active
                                    ? context.colors.amber
                                    : context.colors.text2,
                                fontSize: 12,
                                height: 1.4,
                                fontFeatures: AppTheme.tabularFigures,
                              ),
                            ),
                          ),
                          if (hasPath) ...[
                            const SizedBox(width: 8),
                            Icon(
                              Icons.lock_outline,
                              size: 12,
                              color: context.colors.text2,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                // 窄的时候只留线路，加密由前面的锁表示
                                roomy
                                    ? '端到端加密 · ${callPathLabel(path!)}'
                                    : callPathLabel(path!),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: TextStyle(
                                  color: context.colors.text2,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                          if (showStats) ...[
                            const SizedBox(width: 8),
                            _DetailsToggle(
                              expanded: showDetails,
                              onPressed: onToggleDetails,
                            ),
                          ],
                        ],
                      ),
                    ),
                    AnimatedSize(
                      duration: Motion.medium,
                      curve: Motion.curve,
                      alignment: Alignment.topLeft,
                      child: showStats && showDetails
                          ? _details(context)
                          : const SizedBox(width: double.infinity),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ..._actions(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _details(BuildContext context) {
    final style = TextStyle(
      color: context.colors.text2,
      fontSize: 12,
      fontFeatures: AppTheme.tabularFigures,
    );
    final device = audioStats.playoutDevice;
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            audioStats.compactLabel,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
          if (device != null)
            Text('播放设备：$device', overflow: TextOverflow.ellipsis, style: style),
        ],
      ),
    );
  }

  Widget _volumeButton(BuildContext context) {
    final silent = snapshot.micSilent || snapshot.peerSilent;
    final button = _BarButton(
      label: '音量',
      // 不点开也要看得出对方听不到你，或你听不到对方；闭麦更要紧，排在前面。
      icon: snapshot.micSilent
          ? Icons.mic_off
          : snapshot.peerSilent
          ? Icons.volume_off
          : Icons.volume_up,
      style: context.colors.secondaryButton,
      iconColor: silent ? context.colors.amber : null,
      focusNode: volumeFocusNode,
      onPressed: onToggleVolume,
    );
    final link = volumeLink;
    return TapRegion(
      groupId: CallVolumePanel,
      child: link == null
          ? button
          : CompositedTransformTarget(link: link, child: button),
    );
  }

  List<Widget> _actions(BuildContext context) {
    switch (snapshot.phase) {
      case CallPhase.incoming:
        return [
          _BarButton(
            label: '拒接',
            icon: Icons.call_end,
            style: context.colors.secondaryButton,
            onPressed: () => unawaited(calls.decline()),
          ),
          const SizedBox(width: 8),
          _BarButton(
            label: '接听',
            icon: Icons.call,
            style: context.colors.primaryButton,
            onPressed: () => unawaited(calls.accept()),
          ),
        ];
      case CallPhase.outgoing:
      case CallPhase.connecting:
      case CallPhase.active:
        return [
          _volumeButton(context),
          const SizedBox(width: 8),
          _BarButton(
            label: '挂断',
            icon: Icons.call_end,
            style: context.colors.dangerFilledButton,
            onPressed: () => unawaited(calls.hangup()),
          ),
        ];
      case CallPhase.ended:
        return [
          _BarButton(
            label: '关闭',
            icon: Icons.close,
            style: context.colors.secondaryButton,
            onPressed: calls.dismiss,
          ),
        ];
      case CallPhase.idle:
        return const [];
    }
  }
}

/// “音量”按钮打开的面板：自己的麦克风和对方的声音，各有电平、静音和滑块。
class CallVolumePanel extends StatelessWidget {
  const CallVolumePanel({
    super.key,
    required this.calls,
    required this.snapshot,
    required this.micLevel,
    required this.peerLevel,
  });

  static const width = 320.0;

  final CallService calls;
  final CallSnapshot snapshot;

  /// 本端麦克风电平，0.0–1.0，还没乘上麦克风音量。
  final double micLevel;

  /// 实际播放出来的对方声音的电平，0.0–1.0，已经乘过音量。
  final double peerLevel;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: context.colors.popupDecoration(),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _VolumeRow(
                label: '麦克风',
                level: snapshot.muted ? 0 : micLevel * snapshot.micVolume,
                muted: snapshot.muted,
                mutedIcon: Icons.mic_off,
                icon: Icons.mic_none,
                volume: snapshot.micVolume,
                onMuted: calls.setMuted,
                onVolume: calls.setMicVolume,
              ),
              const SizedBox(height: 12),
              _VolumeRow(
                label: '对方',
                level: snapshot.peerSilent ? 0 : peerLevel,
                muted: snapshot.peerMuted,
                mutedIcon: Icons.volume_off,
                icon: Icons.volume_up,
                volume: snapshot.peerVolume,
                onMuted: calls.setPeerMuted,
                onVolume: calls.setPeerVolume,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({
    required this.label,
    required this.level,
    required this.muted,
    required this.mutedIcon,
    required this.icon,
    required this.volume,
    required this.onMuted,
    required this.onVolume,
  });

  final String label;
  final double level;
  final bool muted;
  final IconData mutedIcon;
  final IconData icon;
  final double volume;
  final ValueChanged<bool> onMuted;
  final ValueChanged<double> onVolume;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final percent = '${(volume * 100).round()}%';
    return Column(
      children: [
        Row(
          children: [
            SizedBox(
              width: 48,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(color: colors.text, fontSize: 13),
              ),
            ),
            Expanded(child: AudioLevelBar(level: level)),
            const SizedBox(width: 12),
            // 两种写法一样宽，按下去电平条不会跟着伸缩
            SizedBox(
              width: 112,
              child: _BarButton(
                label: muted ? '取消静音' : '静音',
                icon: muted ? mutedIcon : icon,
                style: colors.secondaryButton,
                iconColor: muted ? colors.amber : null,
                onPressed: () => onMuted(!muted),
              ),
            ),
          ],
        ),
        SizedBox(
          height: 32,
          child: Row(
            children: [
              Expanded(
                // 通话条在导航器外面，没有 Slider 要用的 Overlay，给它包一个。
                child: Overlay.wrap(
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 4,
                      activeTrackColor: colors.accent,
                      inactiveTrackColor: colors.border,
                      thumbColor: colors.accent,
                      overlayColor: colors.accentSoft,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 7,
                        elevation: 0,
                        pressedElevation: 0,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 14,
                      ),
                      showValueIndicator: ShowValueIndicator.never,
                    ),
                    child: Semantics(
                      label: '$label音量',
                      child: Slider(
                        value: volume,
                        semanticFormatterCallback: (_) => percent,
                        onChanged: onVolume,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  percent,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: TextStyle(
                    color: colors.text2,
                    fontSize: 12,
                    fontFeatures: AppTheme.tabularFigures,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// “详情”：展开或收起通话诊断。
class _DetailsToggle extends StatelessWidget {
  const _DetailsToggle({required this.expanded, required this.onPressed});

  final bool expanded;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onPressed: onPressed,
      builder: (context, states) {
        final color = states.contains(WidgetState.hovered)
            ? context.colors.text
            : context.colors.text2;
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('详情', style: TextStyle(color: color, fontSize: 12)),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 16,
                color: color,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.style,
    this.iconColor,
    this.focusNode,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final ButtonStyle style;
  final FocusNode? focusNode;

  /// 不给就和文字一个颜色。
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      style: style,
      focusNode: focusNode,
      onPressed: onPressed,
      icon: Icon(icon, color: iconColor),
      label: Text(label),
    );
  }
}

/// 状态一行字。[now] 用来算通话时长。
String callStatusText(CallSnapshot snapshot, DateTime now) {
  switch (snapshot.phase) {
    case CallPhase.idle:
      return '';
    case CallPhase.outgoing:
      return snapshot.remoteRinging ? '对方响铃中…' : '正在呼叫…';
    case CallPhase.incoming:
      return '语音来电';
    case CallPhase.connecting:
      return '正在接通…';
    case CallPhase.active:
      if (snapshot.reconnecting) return '正在重新连接…';
      final started = snapshot.connectedAt;
      return started == null
          ? '通话中'
          : formatCallDuration(now.difference(started));
    case CallPhase.ended:
      return callEndText(snapshot.endReason);
  }
}

String callEndText(CallEndReason? reason) {
  switch (reason) {
    case CallEndReason.hangup:
    case CallEndReason.remoteHangup:
    case null:
      return '通话已结束';
    case CallEndReason.rejected:
      return '对方已拒接';
    case CallEndReason.declined:
      return '已拒接';
    case CallEndReason.busy:
      return '对方正在通话中';
    case CallEndReason.offline:
      return '对方不在线';
    case CallEndReason.timeout:
      return '对方无应答';
    case CallEndReason.missed:
      return '未接来电';
    case CallEndReason.failed:
      return '通话连接失败';
  }
}

String formatCallDuration(Duration duration) {
  final seconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  String two(int value) => value.toString().padLeft(2, '0');
  final hours = seconds ~/ 3600;
  final rest = '${two(seconds % 3600 ~/ 60)}:${two(seconds % 60)}';
  return hours > 0 ? '$hours:$rest' : rest;
}

String callPathLabel(IcePathType path) {
  switch (path) {
    case IcePathType.lan:
      return '局域网直连';
    case IcePathType.zerotier:
      return 'ZeroTier 直连';
    case IcePathType.srflx:
      return '公网直连';
    case IcePathType.relay:
      return '云端中继';
    case IcePathType.unknown:
      return '路径未知';
  }
}

/// 有没有“音量”可调：来电没接、已经结束时没有。
bool _canAdjustVolume(CallSnapshot snapshot) {
  return snapshot.phase == CallPhase.outgoing ||
      snapshot.phase == CallPhase.connecting ||
      snapshot.phase == CallPhase.active;
}

/// 电平条；[level] 按 0.0–1.0 解读，宽度由外面给。
class AudioLevelBar extends StatelessWidget {
  const AudioLevelBar({super.key, required this.level});

  final double level;

  static const _segments = 8;

  @override
  Widget build(BuildContext context) {
    final filled = (level.clamp(0.0, 1.0) * _segments).ceil();
    return SizedBox(
      height: 12,
      child: Row(
        // 不拉伸的话每一格高度是 0，整条电平条看不见。
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _segments; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: i < filled
                      ? context.colors.text2
                      : context.colors.border,
                  borderRadius: AppTheme.pill,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
