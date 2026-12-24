/// 「关于」对话框：版本号和客户端下载地址。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../desktop/appearance.dart';
import '../desktop/autostart.dart';
import '../update/app_update.dart';
import 'app_theme.dart';
import 'busy_action.dart';
import 'chat_text.dart' show openExternalLink;
import 'confirm_dialog.dart';

/// 发布页，给用户下载客户端。
const kClientDownloadUrl = 'https://github.com/TommyDeng/Whisper/releases';

/// 把 [version] 和 [build] 排成一行，例如 `1.0.3（4）`。
String formatAppVersion(String version, String build) {
  final v = version.trim();
  final b = build.trim();
  if (v.isEmpty && b.isEmpty) return '未知版本';
  if (b.isEmpty) return v;
  if (v.isEmpty) return b;
  return '$v（$b）';
}

/// 弹出关于对话框。[appearance] 为 null 时不显示外观；[autostart] 为 null 时不显示开机启动开关；
/// [updater] 为 null 时不检查新版本；[openLogFolder] 为 null 时不显示打开日志文件夹。
/// 更新装好后调用 [onQuitForUpdate] 退出应用。
Future<void> showAboutWhisperDialog(
  BuildContext context, {
  Appearance? appearance,
  Autostart? autostart,
  AppUpdater? updater,
  Future<void> Function()? onQuitForUpdate,
  Future<void> Function()? openLogFolder,
}) {
  return showTermDialog<void>(
    context: context,
    builder: (context) => _AboutDialog(
      appearance: appearance,
      autostart: autostart,
      updater: updater,
      onQuitForUpdate: onQuitForUpdate ?? () async {},
      openLogFolder: openLogFolder,
    ),
  );
}

class _AboutDialog extends StatefulWidget {
  const _AboutDialog({
    required this.appearance,
    required this.autostart,
    required this.updater,
    required this.onQuitForUpdate,
    required this.openLogFolder,
  });

  final Appearance? appearance;
  final Autostart? autostart;
  final AppUpdater? updater;
  final Future<void> Function() onQuitForUpdate;
  final Future<void> Function()? openLogFolder;

  @override
  State<_AboutDialog> createState() => _AboutDialogState();
}

class _AboutDialogState extends State<_AboutDialog> {
  String _versionText = '正在读取…';
  String? _version;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVersion());
  }

  /// 对话框先开，版本号读到了再填上。
  Future<void> _loadVersion() async {
    String text;
    String? version;
    try {
      final info = await PackageInfo.fromPlatform();
      text = formatAppVersion(info.version, info.buildNumber);
      version = info.version;
    } catch (_) {
      text = '无法读取';
    }
    if (!mounted) return;
    setState(() {
      _versionText = text;
      _version = version;
    });
  }

  Future<void> _copyLink() async {
    try {
      await Clipboard.setData(const ClipboardData(text: kClientDownloadUrl));
    } catch (_) {
      if (mounted) showToast(context, '没能复制，请再试一次。', error: true);
      return;
    }
    if (mounted) showToast(context, '已复制下载地址');
  }

  Future<void> _openLogs() async {
    try {
      await widget.openLogFolder!();
    } catch (_) {
      if (mounted) showToast(context, '无法打开日志文件夹。', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final updater = widget.updater;
    final version = _version;
    final appearance = widget.appearance;
    final autostart = widget.autostart;
    return TermDialog(
      title: '关于耳语',
      width: 400,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '版本 $_versionText',
            style: TextStyle(
              color: context.colors.text,
              fontSize: 14,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
          if (updater != null)
            // 版本号没读到之前先占住位置，对话框不跳
            version == null
                ? const SizedBox(height: 23)
                : UpdateSection(
                    updater: updater,
                    currentVersion: version,
                    onQuit: widget.onQuitForUpdate,
                  ),
          if (appearance != null ||
              autostart != null ||
              widget.openLogFolder != null) ...[
            const SizedBox(height: 16),
            const Divider(),
          ],
          if (appearance != null) ...[
            const SizedBox(height: 8),
            AppearancePicker(appearance: appearance),
          ],
          if (autostart != null) ...[
            const SizedBox(height: 8),
            AutostartSwitch(autostart: autostart),
          ],
          if (widget.openLogFolder != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '错误日志',
                        style: TextStyle(
                          color: context.colors.text,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        '只在本机，不含聊天内容',
                        style: TextStyle(
                          color: context.colors.text2,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                BusyAction(
                  onRun: _openLogs,
                  system: true,
                  builder: (context, onPressed, busy) => TextButton(
                    onPressed: onPressed,
                    child: BusyLabel('打开日志文件夹', busy: busy),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          const Divider(),
          const SizedBox(height: 16),
          Text(
            '客户端下载',
            style: TextStyle(color: context.colors.text2, fontSize: 12),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: _DownloadLink(onOpenFailed: _onOpenFailed)),
              BusyIconButton(
                tooltip: '复制链接',
                icon: Icons.copy,
                iconSize: 16,
                system: true,
                onRun: _copyLink,
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => closeTermDialog(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  void _onOpenFailed() {
    if (mounted) showToast(context, '无法打开这个链接', error: true);
  }
}

/// 下载地址：点了用系统浏览器打开。
class _DownloadLink extends StatelessWidget {
  const _DownloadLink({required this.onOpenFailed});

  final VoidCallback onOpenFailed;

  @override
  Widget build(BuildContext context) {
    return BusyAction(
      system: true,
      onRun: () async {
        if (!await openExternalLink(kClientDownloadUrl)) onOpenFailed();
      },
      builder: (context, onPressed, busy) => Pressable(
        onPressed: onPressed,
        builder: (context, states) => Container(
          constraints: const BoxConstraints(minHeight: 28),
          alignment: Alignment.centerLeft,
          child: Text(
            kClientDownloadUrl,
            style: TextStyle(
              color: context.colors.link,
              fontSize: 13,
              decoration:
                  states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.focused)
                  ? TextDecoration.underline
                  : null,
              decorationColor: context.colors.link,
            ),
          ),
        ),
      ),
    );
  }
}

/// 版本号下面的更新区：打开时查一次最新版本，有新版本就给出「更新客户端」。
class UpdateSection extends StatefulWidget {
  const UpdateSection({
    super.key,
    required this.updater,
    required this.currentVersion,
    required this.onQuit,
  });

  final AppUpdater updater;
  final String currentVersion;

  /// 新版本装好后退出当前应用，新版本会自己启动。
  final Future<void> Function() onQuit;

  @override
  State<UpdateSection> createState() => _UpdateSectionState();
}

enum _UpdatePhase { checking, unknown, upToDate, available, working, done }

class _UpdateSectionState extends State<UpdateSection> {
  var _phase = _UpdatePhase.checking;
  String? _latest;
  String? _status;
  String? _error;

  /// 从点「更新客户端」到装完；期间再点无效。
  final _busy = BusyController();

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final latest = await widget.updater.latestVersion();
    if (!mounted) return;
    setState(() {
      _latest = latest;
      if (latest == null) {
        _phase = _UpdatePhase.unknown;
      } else if (compareVersions(latest, widget.currentVersion) > 0) {
        _phase = _UpdatePhase.available;
      } else {
        _phase = _UpdatePhase.upToDate;
      }
    });
  }

  bool get _manual => widget.updater.kind == InstallKind.manual;

  Future<void> _update() async {
    final latest = _latest;
    if (latest == null) return;
    if (_manual) {
      if (!await openExternalLink('$kReleasesUrl/tag/v$latest') && mounted) {
        showToast(context, '无法打开这个链接', error: true);
      }
      return;
    }
    final confirmed = await showTermConfirm(
      context,
      title: '更新到 $latest？',
      body: widget.updater.kind == InstallKind.linuxDeb
          ? '会下载并安装新版本，安装时系统会问一次管理员密码。装好后耳语会自动重启，正在进行的通话会断开。'
          : '会下载并安装新版本。装好后耳语会自动重启，正在进行的通话会断开。',
      confirmLabel: '更新',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _phase = _UpdatePhase.working;
      _status = '正在下载…';
      _error = null;
    });
    try {
      await widget.updater.downloadAndInstall(
        latest,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _status = '正在下载… ${(progress * 100).floor()}%');
        },
        onInstalling: () {
          if (mounted) setState(() => _status = '正在安装…');
        },
      );
    } on UpdateException catch (error) {
      if (mounted) {
        setState(() {
          _phase = _UpdatePhase.available;
          _error = error.message;
        });
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() {
          _phase = _UpdatePhase.available;
          _error = '更新没有成功';
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _phase = _UpdatePhase.done;
        _status = '正在重启…';
      });
    }
    await widget.onQuit();
  }

  @override
  Widget build(BuildContext context) {
    final hint = TextStyle(color: context.colors.text2, fontSize: 12);
    final Widget child;
    switch (_phase) {
      case _UpdatePhase.checking:
        child = Text('正在检查更新…', style: hint);
      case _UpdatePhase.unknown:
        child = Text('没能检查更新', style: hint);
      case _UpdatePhase.upToDate:
        child = Text('已是最新版本', style: hint);
      case _UpdatePhase.working:
      case _UpdatePhase.done:
        child = Text(_status ?? '', style: hint);
      case _UpdatePhase.available:
        child = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '有新版本 $_latest',
                    style: TextStyle(color: context.colors.amber, fontSize: 13),
                  ),
                ),
                FilledButton(
                  onPressed: () => unawaited(_busy.run(_update)),
                  child: Text(_manual ? '前往下载' : '更新客户端'),
                ),
              ],
            ),
            if (_manual) Text('这份客户端不是用安装包装的，需要手动下载新版本。', style: hint),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: context.colors.alertText, fontSize: 12),
              ),
          ],
        );
    }
    return Padding(padding: const EdgeInsets.only(top: 4), child: child);
  }
}

/// 「外观」：跟随系统、浅色、深色三选一，点了马上换。
///
/// 整行只占一个 Tab 位，← → 换选项。
class AppearancePicker extends StatefulWidget {
  const AppearancePicker({super.key, required this.appearance});

  final Appearance appearance;

  @override
  State<AppearancePicker> createState() => _AppearancePickerState();
}

class _AppearancePickerState extends State<AppearancePicker> {
  static const _options = [
    (ThemeMode.system, '跟随系统'),
    (ThemeMode.light, '浅色'),
    (ThemeMode.dark, '深色'),
  ];

  final _focusNode = FocusNode();
  var _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _choose(ThemeMode mode) async {
    if (mode == widget.appearance.value) return;
    final saved = await widget.appearance.choose(mode);
    if (!saved && mounted) {
      showToast(context, '没能保存，重启后会变回原来的外观', error: true);
    }
  }

  void _move(int step) {
    final now = _options.indexWhere((o) => o.$1 == widget.appearance.value);
    final next = (now + step).clamp(0, _options.length - 1);
    unawaited(_choose(_options[next].$1));
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '外观',
            style: TextStyle(color: context.colors.text, fontSize: 14),
          ),
        ),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _move(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _move(1),
          },
          child: FocusableActionDetector(
            focusNode: _focusNode,
            onShowFocusHighlight: (value) => setState(() => _focused = value),
            child: FocusRing(
              visible: _focused,
              corners: AppTheme.corners,
              child: ValueListenableBuilder(
                valueListenable: widget.appearance,
                builder: (context, selected, _) => Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: context.colors.border,
                    borderRadius: AppTheme.corners,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (mode, label) in _options)
                        _segment(context, mode, label, mode == selected),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _segment(
    BuildContext context,
    ThemeMode mode,
    String label,
    bool selected,
  ) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: ExcludeFocus(
        child: Pressable(
          onPressed: () {
            _focusNode.requestFocus();
            unawaited(_choose(mode));
          },
          scale: Motion.widePressedScale,
          builder: (context, states) => Container(
            constraints: const BoxConstraints(minHeight: 28),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? context.colors.accent
                  : layerTint(context, Colors.transparent, states),
              borderRadius: const BorderRadius.all(Radius.circular(8)),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? context.colors.onAccent : context.colors.text,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「开机自动启动」开关。状态直接读系统里的启动项，改动立即生效。
class AutostartSwitch extends StatefulWidget {
  const AutostartSwitch({super.key, required this.autostart});

  final Autostart autostart;

  @override
  State<AutostartSwitch> createState() => _AutostartSwitchState();
}

class _AutostartSwitchState extends State<AutostartSwitch> {
  /// 开关现在的样子；还没读到系统状态时为 null，先不可点。
  bool? _enabled;
  final _busy = BusyController();
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _busy.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final enabled = await _read() ?? false;
    if (mounted) setState(() => _enabled = enabled);
  }

  /// 系统里实际的状态；读不到时为 null。
  Future<bool?> _read() async {
    try {
      return await widget.autostart.isEnabled();
    } catch (_) {
      return null;
    }
  }

  void _toggle(bool value) {
    if (_busy.running) return;
    // 先拨过去，系统没设成再拨回来
    setState(() {
      _enabled = value;
      _error = null;
    });
    unawaited(_busy.run(() => _apply(value)));
  }

  Future<void> _apply(bool value) async {
    var done = true;
    try {
      await widget.autostart.setEnabled(value);
    } catch (_) {
      done = false;
    }
    final actual = await _read() ?? (done ? value : !value);
    if (!mounted) return;
    setState(() {
      _enabled = actual;
      _error = actual == value ? null : '设置没有成功';
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '开机自动启动',
                  style: TextStyle(color: context.colors.text, fontSize: 14),
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: context.colors.alertText,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          ListenableBuilder(
            listenable: _busy,
            builder: (context, _) => _busy.showing
                ? Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: BusySpinner(size: 14, color: context.colors.text2),
                  )
                : const SizedBox.shrink(),
          ),
          TermSwitch(
            value: enabled ?? false,
            onChanged: enabled == null ? null : _toggle,
          ),
        ],
      ),
    );
  }
}
