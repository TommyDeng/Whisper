/// 耳语 Whisper - 联系人列表界面
///
/// 宽窗口左右分栏：左边联系人，右边聊天；窄窗口退回单栏。
/// 安全状态（已验证/未验证）常驻显示。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_services.dart';
import '../contact/contact.dart';
import '../desktop/autostart.dart';
import '../storage/local_db.dart';
import '../update/app_update.dart';
import '../pairing/pairing_manager.dart';
import '../pairing/pairing_page.dart';
import 'about.dart';
import 'app_theme.dart';
import 'busy_action.dart';
import 'chat_screen.dart';
import 'confirm_dialog.dart';
import 'file_transfer_ui.dart' show openFileWithSystem;
import 'safety_code_dialog.dart';
import 'term_menu.dart';

/// 联系人条目
class ContactItem extends StatefulWidget {
  const ContactItem({
    super.key,
    required this.contact,
    required this.onTap,
    required this.onMenu,
    this.online = false,
    this.unread = 0,
    this.selected = false,
    this.focused = false,
  });

  /// 行高，行与行之间不留空。
  static const double height = 56;

  final Contact contact;
  final bool online;
  final int unread;

  /// 分栏时右边正在看的就是这位联系人。
  final bool selected;

  /// 键盘正停在这一行上。
  final bool focused;
  final VoidCallback onTap;

  /// 在这个位置（全局坐标）点了右键。
  final ValueChanged<Offset> onMenu;

  @override
  State<ContactItem> createState() => _ContactItemState();
}

class _ContactItemState extends State<ContactItem> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final contact = widget.contact;
    final selected = widget.selected;
    final rowColor = selected
        ? AppTheme.accentSoft
        : (_hovered ? AppTheme.hover : AppTheme.panel);
    final subtitle = !contact.hasSession
        ? '旧版联系人，需要重新配对'
        : (widget.online ? '在线' : '离线');
    return Semantics(
      button: true,
      selected: selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
          child: Container(
            key: ValueKey('contact-row-${contact.deviceId}'),
            height: ContactItem.height,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: rowColor,
              borderRadius: AppTheme.corners,
            ),
            foregroundDecoration: widget.focused
                ? BoxDecoration(
                    borderRadius: AppTheme.corners,
                    border: Border.all(color: AppTheme.accent, width: 2),
                  )
                : null,
            child: Row(
              children: [
                ContactMark(
                  name: contact.name,
                  online: widget.online,
                  ring: rowColor,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              contact.name,
                              style: TextStyle(
                                color: selected
                                    ? AppTheme.textBright
                                    : AppTheme.text,
                                fontSize: 14.5,
                                fontWeight: widget.unread > 0
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: contact.isVerified ? '已验证安全码' : '还没验证安全码',
                            child: SecurityIcon(
                              status: contact.isVerified
                                  ? SecurityStatus.verified
                                  : SecurityStatus.unverified,
                              size: 14,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: AppTheme.text2,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (widget.unread > 0) ...[
                  const SizedBox(width: 8),
                  _UnreadBadge(count: widget.unread),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 可以用键盘操作的联系人列表。
///
/// 整个列表是一个 Tab 停留点：上下键移动，回车打开，菜单键或 Shift+F10 打开右键菜单。
class ContactListView extends StatefulWidget {
  const ContactListView({
    super.key,
    required this.contacts,
    required this.selectedId,
    required this.isOnline,
    required this.unreadOf,
    required this.onOpen,
    required this.onMenu,
  });

  final List<Contact> contacts;
  final String? selectedId;
  final bool Function(Contact contact) isOnline;
  final int Function(Contact contact) unreadOf;
  final ValueChanged<Contact> onOpen;

  /// 打开这位联系人的菜单；第二个参数是菜单要贴着的地方（全局坐标）。
  final void Function(Contact contact, Rect anchor) onMenu;

  @override
  State<ContactListView> createState() => _ContactListViewState();
}

class _ContactListViewState extends State<ContactListView> {
  final _focus = FocusNode(debugLabel: 'ContactList');
  final _scroll = ScrollController();

  /// 键盘停在哪一位；还没用过键盘时为 null，不画焦点框。
  String? _cursorId;
  int _cursorIndex = 0;

  /// 一打开应用列表就有焦点（上下键马上能用），但先不画焦点框。
  bool _autofocused = true;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focus.hasFocus) {
      if (!_autofocused && _cursorId == null) _place(_current());
      _autofocused = false;
    }
    setState(() {});
  }

  /// 键盘现在停在第几位。那位被删掉了就停在原来的位置上；还没用过键盘时从选中的开始。
  int _current() {
    final contacts = widget.contacts;
    final id = _cursorId ?? widget.selectedId;
    final index = contacts.indexWhere((contact) => contact.deviceId == id);
    return index >= 0 ? index : _cursorIndex.clamp(0, contacts.length - 1);
  }

  void _place(int index) {
    _cursorIndex = index;
    _cursorId = widget.contacts[index].deviceId;
    if (!_scroll.hasClients) return;
    final top = index * ContactItem.height;
    final position = _scroll.position;
    final low = top + ContactItem.height - position.viewportDimension;
    final target = position.pixels.clamp(low, top).toDouble();
    if (target != position.pixels) {
      _scroll.jumpTo(target.clamp(0, position.maxScrollExtent).toDouble());
    }
  }

  /// 第 [index] 行名字下面那一小块（全局坐标），菜单从这里弹出。
  Rect _anchorOf(int index) {
    final box = _focus.context!.findRenderObject()! as RenderBox;
    final top = index * ContactItem.height - _scroll.offset;
    return box.localToGlobal(Offset(64, top + ContactItem.height - 8)) &
        Size.zero;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || widget.contacts.isEmpty) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final menu =
        key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 && keyboard.isShiftPressed);
    if (!menu &&
        (keyboard.isShiftPressed ||
            keyboard.isControlPressed ||
            keyboard.isAltPressed ||
            keyboard.isMetaPressed)) {
      return KeyEventResult.ignored;
    }
    final index = _current();
    final last = widget.contacts.length - 1;
    // 第一次按上下键先停在现在这一位，不跳过它
    final moving = _cursorId != null;
    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        setState(() => _place(moving ? math.min(index + 1, last) : index));
      case LogicalKeyboardKey.arrowUp:
        setState(() => _place(moving ? math.max(index - 1, 0) : index));
      case LogicalKeyboardKey.home:
        setState(() => _place(0));
      case LogicalKeyboardKey.end:
        setState(() => _place(last));
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent) {
          setState(() => _place(index));
          widget.onOpen(widget.contacts[index]);
        }
      default:
        if (!menu) return KeyEventResult.ignored;
        if (event is KeyDownEvent) {
          setState(() => _place(index));
          widget.onMenu(widget.contacts[index], _anchorOf(index));
        }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cursor = _focus.hasFocus && _cursorId != null ? _current() : -1;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListView.builder(
        controller: _scroll,
        itemExtent: ContactItem.height,
        itemCount: widget.contacts.length,
        itemBuilder: (context, index) {
          final contact = widget.contacts[index];
          return ContactItem(
            contact: contact,
            online: widget.isOnline(contact),
            unread: widget.unreadOf(contact),
            selected: contact.deviceId == widget.selectedId,
            focused: index == cursor,
            onTap: () => widget.onOpen(contact),
            onMenu: (position) => widget.onMenu(contact, position & Size.zero),
          );
        },
      ),
    );
  }
}

/// 联系人列表页面
class ContactsListScreen extends StatefulWidget {
  const ContactsListScreen({
    super.key,
    this.loadContacts,
    this.loadUnread,
    this.isOnline,
    this.chatBuilder,
    this.removeContact,
    this.saveVerified,
    this.clearAllData,
    this.updates,
  });

  /// 下面几个参数只给测试用：正式界面读本地库、走 [AppServices]。
  final Future<List<Contact>> Function()? loadContacts;
  final Future<Map<String, int>> Function()? loadUnread;
  final bool Function(Contact contact)? isOnline;

  /// 造聊天界面；[onBack] 只在单栏时不为 null。
  final Widget Function(Contact contact, VoidCallback? onBack)? chatBuilder;
  final Future<void> Function(Contact contact)? removeContact;
  final Future<void> Function(Contact contact, bool verified)? saveVerified;
  final Future<void> Function()? clearAllData;

  /// 消息、文件、在线状态有更新。
  final Stream<void>? updates;

  @override
  State<ContactsListScreen> createState() => _ContactsListScreenState();
}

class _ContactsListScreenState extends State<ContactsListScreen> {
  final _services = AppServices.instance;
  final List<StreamSubscription<void>> _subscriptions = [];
  List<Contact> _contacts = [];
  Map<String, int> _unread = {};
  bool _isLoading = true;

  /// 正在删除的联系人：列表里先去掉，没删成再放回原位。
  final _removing = <String>{};

  /// 各个入口打开的窗口：没关之前再点无效。
  final _busy = BusyGroup();

  /// 消息和文件的更新合在一起，过这么久才刷新一次列表。
  static const _refreshDelay = Duration(milliseconds: 100);
  Timer? _refresh;
  Future<void>? _loading;
  bool _loadAgain = false;

  /// 正在看的联系人（按设备 id 记）。分栏时显示在右边，单栏时整页显示。
  String? _selectedId;

  /// 造好的聊天界面。刷新列表时原样再用，聊天区不跟着重画。
  ({Contact contact, bool back, Widget widget})? _chat;

  List<Contact> get _visible => [
    for (final contact in _contacts)
      if (!_removing.contains(contact.deviceId)) contact,
  ];

  Contact? get _selected {
    for (final contact in _visible) {
      if (contact.deviceId == _selectedId) return contact;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final updates = widget.updates;
    _subscriptions.addAll([
      // 新消息会改变排序，在线状态会改变副标题
      if (updates != null)
        updates.listen((_) => _scheduleRefresh())
      else ...[
        _services.messaging.updates.listen((_) => _scheduleRefresh()),
        _services.files.updates.listen((_) => _scheduleRefresh()),
      ],
      _services.pairing.changes.listen((_) {
        if (mounted) setState(() {});
      }),
      _services.pairing.notices.listen((notice) {
        if (notice.kind == PairingNoticeKind.contactAdded) {
          unawaited(_loadContacts());
        }
      }),
    ]);
    unawaited(_loadContacts());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _busy.dispose();
    super.dispose();
  }

  void _scheduleRefresh() {
    _refresh ??= Timer(_refreshDelay, () => unawaited(_loadContacts()));
  }

  /// 重新读联系人和未读数。正在读的话，读完再读一次，不会用旧结果盖掉新的。
  Future<void> _loadContacts() {
    _refresh?.cancel();
    _refresh = null;
    _loadAgain = true;
    return _loading ??= _load();
  }

  Future<void> _load() async {
    while (_loadAgain && mounted) {
      _loadAgain = false;
      List<Contact> contacts;
      Map<String, int> unread;
      try {
        contacts = await (widget.loadContacts ?? ContactStore.getAllContacts)();
      } catch (_) {
        contacts = _contacts;
      }
      try {
        unread = await (widget.loadUnread ?? LocalDatabase.unreadCounts)();
      } catch (_) {
        unread = _unread;
      }
      if (!mounted) break;
      setState(() {
        _contacts = contacts;
        _unread = unread;
        _isLoading = false;
      });
    }
    _loading = null;
  }

  int _unreadFor(Contact contact) {
    var count = _unread[contact.sessionId] ?? 0;
    try {
      count += _services.files
          .incoming(contact.sessionId)
          .where((item) => item.needsAccept)
          .length;
    } catch (_) {}
    return count;
  }

  /// 打开一个窗口；它关掉之前，同一个入口再点无效。
  void _openOnce(String name, Future<void> Function() open) =>
      unawaited(_busy.of(name).run(open));

  void _openPairing() => _openOnce('pairing', () async {
    if (mounted) await showPairingDialog(context);
    await _loadContacts();
  });

  void _openChat(Contact contact) {
    if (!contact.hasSession) {
      showToast(context, '这位联系人是旧版本添加的，请删除后重新配对。');
      return;
    }
    if (_selectedId == contact.deviceId) return;
    // 让出焦点，新的聊天界面打开后输入框才能拿到
    FocusManager.instance.primaryFocus?.unfocus();
    // 不跳页：分栏时换右边的内容，单栏时在原地换成聊天。
    setState(() => _selectedId = contact.deviceId);
  }

  void _closeChat() {
    setState(() => _selectedId = null);
    unawaited(_loadContacts());
  }

  void _openContactMenu(Contact contact, Rect anchor) {
    unawaited(
      showTermMenu(context, anchor, [
        TermMenuItem(
          '查看安全码',
          () => _openOnce('safety', () => _showSafetyCode(contact)),
        ),
        TermMenuItem(
          '删除联系人…',
          () => _openOnce('delete', () => _deleteContact(contact)),
          danger: true,
        ),
      ]),
    );
  }

  Future<void> _showSafetyCode(Contact contact) async {
    if (!mounted) return;
    final changed = await showSafetyCodeDialog(
      context,
      contact,
      save: (verified) =>
          widget.saveVerified?.call(contact, verified) ??
          ContactStore.updateContactVerification(contact.deviceId, verified),
    );
    if (changed != null) await _loadContacts();
  }

  Future<void> _deleteContact(Contact contact) async {
    if (!mounted) return;
    final confirmed = await showTermConfirm(
      context,
      title: '删除 ${contact.name}？',
      body: '本机上与这位联系人的聊天记录会一并删除，且无法恢复。',
      confirmLabel: '删除',
      danger: true,
    );
    if (confirmed) unawaited(_remove(contact));
  }

  /// 那一行（和右边正开着的聊天）先收起，再真的删；没删成就放回来。
  Future<void> _remove(Contact contact) async {
    final id = contact.deviceId;
    if (!mounted || !_removing.add(id)) return;
    setState(() {});
    try {
      await (widget.removeContact ?? _services.removeContact)(contact);
    } catch (_) {
      if (!mounted) return;
      setState(() => _removing.remove(id));
      showToast(context, '没能删除 ${contact.name}，请再试一次。', error: true);
      return;
    }
    if (_selectedId == id) _selectedId = null;
    await _loadContacts();
    if (mounted) setState(() => _removing.remove(id));
  }

  Future<void> _clearAllData() async {
    if (!mounted) return;
    var message = '已清除全部数据';
    var failed = false;
    final confirmed = await showTermConfirm(
      context,
      title: '清除全部数据？',
      body:
          '本机上的聊天记录、联系人和你的身份都会被删除，且无法恢复。\n\n'
          '之后你会得到一个新的身份，需要和每位联系人重新配对。对方设备上的记录不受影响。',
      confirmLabel: '全部清除',
      danger: true,
      onConfirm: () async {
        // 先收起聊天，它不再碰正在删的数据
        if (mounted) setState(() => _selectedId = null);
        try {
          await (widget.clearAllData ?? _services.clearAllData)();
        } catch (_) {
          message = '没能清除完，请重启应用后再试一次';
          failed = true;
        }
        await _loadContacts();
      },
    );
    if (confirmed && mounted) showToast(context, message, error: failed);
  }

  /// 「更多」菜单：贴着按钮下沿弹出。
  void _openMoreMenu(BuildContext buttonContext) {
    final button = buttonContext.findRenderObject()! as RenderBox;
    unawaited(
      showTermMenu(
        context,
        button.localToGlobal(const Offset(0, 4)) & button.size,
        [
          TermMenuItem(
            '清除全部数据…',
            () => _openOnce('clear', _clearAllData),
            danger: true,
          ),
        ],
      ),
    );
  }

  void _openAbout() => _openOnce('about', () async {
    if (!mounted) return;
    await showAboutWhisperDialog(
      context,
      autostart: Autostart.forPlatform(),
      updater: GithubAppUpdater.forPlatform(),
      onQuitForUpdate: _services.window.quit,
      openLogFolder: () async =>
          openFileWithSystem((await _services.errorLog.directory()).path),
    );
  });

  /// 窗口至少这么宽才分栏；再窄就退回单栏（先列表，点进去是整页聊天）。
  static const double splitMinWidth = 720;
  static const double _sidebarWidth = 300;

  /// 边栏顶部的图标按钮：比默认的 48 小，三个才放得下。
  static const double _headerButton = 34;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final selected = _selected;
        if (constraints.maxWidth < splitMinWidth) {
          return PaneSwitcher(
            child: selected == null
                ? KeyedSubtree(
                    key: const ValueKey('contacts'),
                    child: Scaffold(body: _buildSidebar(null)),
                  )
                : KeyedSubtree(
                    key: ValueKey('chat-${selected.deviceId}'),
                    child: _buildChat(selected, onBack: _closeChat),
                  ),
          );
        }
        return Scaffold(
          body: Row(
            children: [
              SizedBox(width: _sidebarWidth, child: _buildSidebar(selected)),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(
                child: PaneSwitcher(
                  child: selected == null
                      ? const _NoChatSelected(key: ValueKey('empty'))
                      : KeyedSubtree(
                          key: ValueKey('chat-${selected.deviceId}'),
                          child: _buildChat(selected),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildChat(Contact contact, {VoidCallback? onBack}) {
    final cached = _chat;
    if (cached != null &&
        cached.back == (onBack != null) &&
        _sameForChat(cached.contact, contact)) {
      return cached.widget;
    }
    final chat =
        widget.chatBuilder?.call(contact, onBack) ??
        ChatScreen(
          // 换人就换一个新的聊天界面：没发出去的字不带到别人那里。
          key: ValueKey('chat-${contact.deviceId}'),
          contactName: contact.name,
          contact: contact,
          onBack: onBack,
          onRead: _scheduleRefresh,
          onContactChanged: _scheduleRefresh,
        );
    _chat = (contact: contact, back: onBack != null, widget: chat);
    return chat;
  }

  /// 聊天界面用得到的内容都没变（最后一条消息的时间不算）。
  static bool _sameForChat(Contact a, Contact b) =>
      a.deviceId == b.deviceId &&
      a.sessionId == b.sessionId &&
      a.peerRole == b.peerRole &&
      a.name == b.name &&
      a.safetyCode == b.safetyCode &&
      a.isVerified == b.isVerified &&
      a.burnAfterRead == b.burnAfterRead;

  Widget _buildSidebar(Contact? selected) {
    final pendingRequests = _services.pairing.incomingRequests.length;
    return ColoredBox(
      color: AppTheme.panel,
      child: Column(
        children: [
          SizedBox(
            height: 64,
            child: Padding(
              padding: const EdgeInsets.only(left: 20, right: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Flexible(
                    child: Text(
                      '耳语',
                      overflow: TextOverflow.clip,
                      softWrap: false,
                      style: TextStyle(
                        color: AppTheme.text,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: TagLabel('WHISPER_'),
                  ),
                  const Spacer(),
                  TermIconButton(
                    tooltip: '添加联系人 / 我的邀请码',
                    size: _headerButton,
                    icon: Icons.person_add_outlined,
                    onPressed: _openPairing,
                  ),
                  TermIconButton(
                    tooltip: '关于',
                    size: _headerButton,
                    icon: Icons.info_outline,
                    onPressed: _openAbout,
                  ),
                  Builder(
                    builder: (buttonContext) => TermIconButton(
                      tooltip: '更多',
                      size: _headerButton,
                      icon: Icons.more_horiz,
                      onPressed: () => _openMoreMenu(buttonContext),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _services.identityManager.unavailable,
            builder: (context, unavailable, _) => unavailable
                ? const _SidebarNotice(
                    icon: Icons.key_off_outlined,
                    color: AppTheme.alert,
                    text:
                        '读不到本机的身份密钥，暂时不能收发消息。正在自动重试；'
                        '如果一直这样，先重启电脑再看。',
                  )
                : const SizedBox.shrink(),
          ),
          ListenableBuilder(
            listenable: _services.updates,
            builder: (context, _) => switch (_services.updates.available) {
              final version? => _SidebarNotice(
                icon: Icons.system_update_alt,
                color: AppTheme.amber,
                text: '有新版本 $version',
                onTap: _openAbout,
              ),
              null => const SizedBox.shrink(),
            },
          ),
          if (pendingRequests > 0)
            _SidebarNotice(
              icon: Icons.person_add_outlined,
              color: AppTheme.accent,
              background: AppTheme.accentSoft,
              text: '有 $pendingRequests 个配对请求等你处理',
              onTap: _openPairing,
            ),
          Expanded(child: _buildList(selected)),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
            child: Row(
              children: [
                const Icon(
                  Icons.shield_outlined,
                  size: 14,
                  color: AppTheme.text3,
                ),
                const SizedBox(width: 6),
                Text(
                  'E2EE · X25519',
                  style: AppTheme.mono(color: AppTheme.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(Contact? selected) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final contacts = _visible;
    if (contacts.isEmpty) {
      return Center(
        child: _EmptyState(
          icon: Icons.person_add_outlined,
          title: '暂无联系人',
          subtitle: '用邀请码添加亲友',
          action: FilledButton.icon(
            onPressed: _openPairing,
            icon: const Icon(Icons.person_add_outlined),
            label: const Text('添加联系人'),
          ),
        ),
      );
    }
    return ContactListView(
      contacts: contacts,
      selectedId: selected?.deviceId,
      isOnline: (contact) =>
          widget.isOnline?.call(contact) ??
          _services.messaging.peerOnline(contact.sessionId),
      unreadOf: _unreadFor,
      onOpen: _openChat,
      onMenu: _openContactMenu,
    );
  }
}

/// 分栏时还没选联系人，右边显示的内容。
class _NoChatSelected extends StatelessWidget {
  const _NoChatSelected({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: AppTheme.bg,
      child: Center(
        child: _EmptyState(
          icon: Icons.chat_bubble_outline,
          title: '选一个联系人开始聊天',
          subtitle: '消息端到端加密，服务器看不到内容',
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppTheme.field,
              borderRadius: AppTheme.corners,
              border: Border.all(color: AppTheme.border),
            ),
            child: Icon(icon, size: 26, color: AppTheme.accent),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppTheme.text,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.text2, fontSize: 12.5),
          ),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ],
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final label = count > 99 ? '99+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.alert,
        borderRadius: AppTheme.corners,
      ),
      // 不用 Container 的 alignment：它会把角标撑满整行的高度。
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          style: const TextStyle(
            color: AppTheme.onAlert,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// 边栏顶部的一条提示；给了 [onTap] 就可以点。
class _SidebarNotice extends StatelessWidget {
  const _SidebarNotice({
    required this.icon,
    required this.color,
    required this.text,
    this.background = AppTheme.field,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: background,
            borderRadius: AppTheme.corners,
          ),
          child: Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (onTap != null)
                Icon(Icons.chevron_right, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
