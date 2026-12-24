/// 会话中继客户端：维持到 `/session/<id>` 的连接，负责重连、重发和确认。
///
/// 协议见 docs/relay-protocol.md 第一节。本类不做加解密，payload 是不透明字符串。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'relay_transport.dart';

/// 连接状态。只有收到 `welcome` 之后才算 [connected]。
enum SessionLinkState {
  disconnected,
  connecting,
  connected,

  /// 中继不认这个会话（没登记过），要重新配对。仍会隔一阵再试。
  unregistered,
}

/// 中继投递过来的一条消息。
class IncomingRelayMessage {
  const IncomingRelayMessage({required this.id, required this.payload, required this.ts});

  final String id;
  final String payload;

  /// 中继收到该消息时的毫秒时间戳。
  final int ts;
}

/// 处理一条收到的消息。正常返回后客户端才向中继发 `ack`；抛异常则不 ack，
/// 中继会在下次重连时再次投递。处理方需要自己按 id 去重。
typedef RelayMessageHandler = Future<void> Function(IncomingRelayMessage message);

/// 待确认队列中的一条消息。
class _PendingMessage {
  _PendingMessage(this.id, this.payload, {required this.background});
  final String id;
  final String payload;
  final bool background;

  /// 已在当前连接上发出，等中继回 `stored`。
  bool sent = false;
}

/// 最近发出的一帧：发出的时刻；是 ack 时还有被确认的消息 ID。
typedef _SentFrame = ({Duration at, String? ackId});

class SessionClient {
  SessionClient({
    required this.baseUri,
    required this.sessionId,
    required this.peer,
    required this.connector,
    required this.onMessage,
    this.backoff = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 30),
    ],
    this.pingInterval = const Duration(seconds: 25),
    this.pongTimeout = const Duration(seconds: 10),
    this.rateWindow = const Duration(seconds: 12),
    this.maxQueuedFrames = 90,
    Duration Function()? clock,
  }) : _clock = clock ?? _monotonicClock();

  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// 中继地址，例如 `wss://whisper.tommydeng.org`。
  final Uri baseUri;
  final String sessionId;

  /// `a`（邀请人）或 `b`（加入者）。
  final String peer;
  final RelayConnector connector;
  final RelayMessageHandler onMessage;

  /// 第 n 次连续失败后等待 `backoff[n-1]` 再连，超出列表长度后一直用最后一项。
  ///
  /// 退避是为了不给中继添负担，所以没连到中继的失败（[RelayUnreachable]）只退到
  /// 第二项：网络一恢复，很快就会连上。
  final List<Duration> backoff;
  final Duration pingInterval;
  final Duration pongTimeout;

  /// 任意 [rateWindow] 内最多发出 [maxQueuedFrames] 帧排队的消息和 ack，其余等着。
  ///
  /// 中继每条连接每 10 秒最多收 120 帧，超过的直接丢弃，也不说丢的是哪一帧。
  /// 这里窗口长 2 秒，留给网络抖动；少 30 帧，留给不排队的通话信令和心跳。
  final Duration rateWindow;
  final int maxQueuedFrames;

  /// 只增不减的时钟，测试里换成假时钟。
  final Duration Function() _clock;

  // =========================================================================
  // Private state
  // =========================================================================

  final _stateController = StreamController<SessionLinkState>.broadcast();
  SessionLinkState _state = SessionLinkState.disconnected;

  final _peerOnlineController = StreamController<bool>.broadcast();
  bool _peerOnline = false;

  final _storedController = StreamController<String>.broadcast();
  final _deliveredController = StreamController<String>.broadcast();
  final _droppedController = StreamController<String>.broadcast();
  final _errorsController = StreamController<RelayError>.broadcast();

  /// 待确认消息队列，按发送顺序。
  final List<_PendingMessage> _pending = [];
  /// 队列中 id 的集合，用于重复 send 去重。
  final Set<String> _pendingIds = {};

  /// 还没发出的 ack（被确认的消息 ID），只属于当前连接。
  final List<String> _ackQueue = [];

  /// 最近 [rateWindow] 内在当前连接上发出的帧，按发送顺序。
  final List<_SentFrame> _recentFrames = [];

  /// 额度用完或被中继限速后，等到它触发再继续发排队的帧。
  Timer? _resumeTimer;

  /// 正因为被中继限速而暂停。
  bool _rateLimited = false;

  RelayConnection? _connection;
  StreamSubscription<String>? _subscription;
  int _connectionGeneration = 0;
  bool _connectionActive = false;

  Timer? _pingTimer;
  Timer? _pongTimeoutTimer;
  Timer? _reconnectTimer;

  /// 已 stop 后不再允许建立新连接或重连。
  bool _stopped = false;

  int _consecutiveFailures = 0;

  /// 每次尝试连接加一；编号对不上的旧尝试，结果一律作废。
  int _attempt = 0;

  /// 有一次尝试还没有结果。
  bool _connecting = false;

  /// 上一次尝试没连到中继。这时状态停在 [SessionLinkState.disconnected]，
  /// 不随着每次重试来回变。
  bool _offline = false;

  // =========================================================================
  // Public getters
  // =========================================================================

  /// 当前状态。
  SessionLinkState get state => _state;

  /// 状态变化（广播流，只在状态确实改变时发出）。
  Stream<SessionLinkState> get states => _stateController.stream;

  /// 对方此刻是否在线。未连接时为 false。
  bool get peerOnline => _peerOnline;

  /// 对方在线状态变化（广播流，只在值确实改变时发出）。
  Stream<bool> get peerOnlineChanges => _peerOnlineController.stream;

  /// 中继已确认入队（`stored`）的消息 ID（广播流）。
  Stream<String> get stored => _storedController.stream;

  /// 对方已确认收到（`delivered`）的消息 ID（广播流）。
  Stream<String> get delivered => _deliveredController.stream;

  /// 因对方不在线而被丢弃（`dropped`）的临时消息 ID（广播流）。
  Stream<String> get dropped => _droppedController.stream;

  /// 错误（广播流）：中继的 `error` 帧，以及 `RelayError('replaced')`。
  Stream<RelayError> get errors => _errorsController.stream;

  /// 已调用 [send]、但还没收到 `stored` 的消息 ID，按 [send] 的顺序。
  List<String> get pendingIds => _pending.map((m) => m.id).toList();

  // =========================================================================
  // Public methods
  // =========================================================================

  /// 开始连接，并在断开后自动重连，直到 [stop]。重复调用无效果。
  void start() {
    if (_running) return;
    _stopped = false;
    _connect();
  }

  /// 连着、正在连，或者等着重连。没 [start] 过、已经 [stop]、或者被同一身份的
  /// 新连接顶掉（4001）之后是 false。
  bool get _running =>
      _connecting || _connectionActive || _reconnectTimer != null;

  /// 马上重连，不等退避；已经连着的也断开重来。
  ///
  /// 用在电脑从睡眠醒来时：旧连接多半已经断了，而本机要等心跳超时才会发现。
  /// 没在运行时无效果。
  void reconnectNow() {
    if (!_running) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pongTimeoutTimer?.cancel();
    _connectionActive = false;
    _connectionGeneration++;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_connection?.close());
    _connection = null;
    _resetSending();
    _setPeerOnline(false);
    _consecutiveFailures = 0;
    _offline = false;
    _connect();
  }

  /// 停止：关闭连接，取消所有定时器，不再重连。未确认的消息仍保留在 [pendingIds] 里。
  Future<void> stop() async {
    _stopped = true;
    _attempt++;
    _connecting = false;
    _offline = false;
    _connectionActive = false;

    // Cancel all timers first so no timer can fire during shutdown.
    _pingTimer?.cancel();
    _pongTimeoutTimer?.cancel();
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _resetSending();

    // Close the connection now so closedByClient is set.
    final connection = _connection;
    _connection = null;
    if (connection != null) {
      unawaited(connection.close());
    }

    _setState(SessionLinkState.disconnected);
    _setPeerOnline(false);

    // Cancel subscription.
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) {
      await subscription.cancel();
    }
  }

  /// 发送一条需要可靠送达的消息。已连接则立即发出；否则先留在待发队列，
  /// 连上（收到 `welcome`）后按顺序发出。收到 `stored` 之前断线的，重连后重发。
  ///
  /// 发得太密时会排队（见 [rateWindow]）。[background] 用于回执：排在普通消息和
  /// ack 后面，免得积压很多回执时用户新写的消息要等它们发完。
  void send(String id, String payload, {bool background = false}) {
    if (_pendingIds.contains(id)) return;
    _pending.add(_PendingMessage(id, payload, background: background));
    _pendingIds.add(id);
    _flush();
  }

  /// 发送一条临时消息（通话信令）。未连接时返回 false 且不发送、不排队。
  bool sendEphemeral(String id, String payload) {
    if (_state != SessionLinkState.connected || !_connectionActive) return false;
    _sendFrame({'type': 'msg', 'id': id, 'payload': payload, 'ephemeral': true});
    return true;
  }

  // =========================================================================
  // Private: connection lifecycle
  // =========================================================================

  Uri _buildUri() => baseUri.replace(
        path: '/session/$sessionId',
        queryParameters: {'peer': peer},
      );

  void _connect() {
    if (_stopped) return;

    final attempt = ++_attempt;
    _connecting = true;

    // 不被中继承认、或者没有网时，重试期间不来回切换显示
    if (_state != SessionLinkState.unregistered && !_offline) {
      _setState(SessionLinkState.connecting);
    }

    connector(_buildUri()).then((connection) {
      if (attempt != _attempt) {
        unawaited(connection.close());
        return;
      }
      _connecting = false;
      if (_offline) {
        _offline = false;
        _setState(SessionLinkState.connecting);
      }
      _establish(connection);
    }, onError: (Object error) {
      if (attempt != _attempt) return;
      _connecting = false;
      _handleFailure(
        unregistered: error is RelayRejected && error.error == 'not-registered',
        unreachable: error is RelayUnreachable,
      );
    });
  }

  void _establish(RelayConnection connection) {
    _connection = connection;
    _connectionGeneration++;
    _connectionActive = true;
    _resetSending();
    final generation = _connectionGeneration;

    _subscription = connection.frames.listen(
      (frame) => _handleFrame(frame, generation),
      onDone: () => _handleConnectionDone(generation, connection.closeCode),
      onError: (_) => _handleConnectionDone(generation, connection.closeCode),
    );
  }

  void _handleFailure({bool unregistered = false, bool unreachable = false}) {
    _consecutiveFailures = unreachable
        ? math.min(_consecutiveFailures + 1, 2)
        : _consecutiveFailures + 1;
    _offline = unreachable;
    _setState(unregistered ? SessionLinkState.unregistered : SessionLinkState.disconnected);
    _setPeerOnline(false);
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    final index = _consecutiveFailures - 1;
    final delay = index < backoff.length ? backoff[index] : backoff.last;
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      if (_stopped) return;
      _connect();
    });
  }

  void _handleConnectionDone(int generation, int? closeCode) {
    if (generation != _connectionGeneration) return;
    if (_stopped) return;

    _connectionActive = false;
    _pingTimer?.cancel();
    _pongTimeoutTimer?.cancel();
    _subscription = null;
    _resetSending();

    _setPeerOnline(false);

    if (closeCode == 4001) {
      _setState(SessionLinkState.disconnected);
      _errorsController.add(const RelayError('replaced'));
      return;
    }

    _handleFailure();
  }

  // =========================================================================
  // Private: ping / pong heartbeat
  // =========================================================================

  void _startPingTimer() {
    _pingTimer?.cancel();
    _pingTimer = Timer(pingInterval, () {
      _sendPing();
      _startPingTimer();
    });
  }

  void _sendPing() {
    if (!_connectionActive) return;
    _sendFrame({'type': 'ping'});
    _startPongTimeoutTimer();
  }

  void _startPongTimeoutTimer() {
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = Timer(pongTimeout, () {
      if (!_connectionActive) return;
      unawaited(_connection?.close());
    });
  }

  // =========================================================================
  // Private: frame handling
  // =========================================================================

  void _handleFrame(String frame, int generation) {
    if (generation != _connectionGeneration) return;

    Map<String, dynamic> json;
    try {
      json = jsonDecode(frame) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = json['type'];
    switch (type) {
      case 'welcome':
        _handleWelcome(json, generation);
        break;
      case 'msg':
        _handleMsg(json, generation);
        break;
      case 'stored':
        _handleStored(json);
        break;
      case 'delivered':
        if (json['id'] is String) {
          _deliveredController.add(json['id']);
        }
        break;
      case 'dropped':
        if (json['id'] is String) {
          _droppedController.add(json['id']);
        }
        break;
      case 'peer-online':
        _setPeerOnline(true);
        break;
      case 'peer-offline':
        _setPeerOnline(false);
        break;
      case 'error':
        _handleError(json);
        break;
      case 'ping':
        _sendFrame({'type': 'pong'});
        break;
      case 'pong':
        _pongTimeoutTimer?.cancel();
        break;
      default:
        // unrecognized type: ignore
        break;
    }
  }

  void _handleWelcome(Map<String, dynamic> json, int generation) {
    if (generation != _connectionGeneration) return;

    _consecutiveFailures = 0;
    _setState(SessionLinkState.connected);

    final peerOnline = json['peerOnline'] == true;
    _setPeerOnline(peerOnline);

    _flush();

    _startPingTimer();
  }

  void _handleStored(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String) return;
    _removePending(id);
    _storedController.add(id);
  }

  void _handleError(Map<String, dynamic> json) {
    final code = json['error'];
    if (code is! String) return;
    final id = json['id'];
    _errorsController.add(RelayError(code, id is String ? id : null));

    if (code == 'bad-id' || code == 'bad-payload' || code == 'too-large') {
      if (id is String) {
        _removePending(id);
      }
    }
    if (code == 'rate-limited') _handleRateLimited();
  }

  /// 中继丢了我们的帧，但没说是哪一帧：停一个窗口，再把还没确认的消息和最近的 ack
  /// 重发一遍。中继按 ID 去重，重复的不会造成影响。
  void _handleRateLimited() {
    if (_rateLimited) return;
    _rateLimited = true;
    for (final message in _pending) {
      message.sent = false;
    }
    _pruneRecentFrames();
    _ackQueue.insertAll(0, [
      for (final frame in _recentFrames) ?frame.ackId,
    ]);
    _resumeAfter(rateWindow);
  }

  void _resumeAfter(Duration delay) {
    _resumeTimer?.cancel();
    _resumeTimer = Timer(delay, () {
      _resumeTimer = null;
      _rateLimited = false;
      _flush();
    });
  }

  void _pruneRecentFrames() {
    final now = _clock();
    _recentFrames.removeWhere((frame) => now - frame.at >= rateWindow);
  }

  void _handleMsg(Map<String, dynamic> json, int generation) {
    if (generation != _connectionGeneration) return;

    final id = json['id'];
    final payload = json['payload'];
    final ts = json['ts'];

    if (id is! String || payload is! String || ts is! int) return;

    final message = IncomingRelayMessage(id: id, payload: payload, ts: ts);
    _enqueueMessage(message, generation);
  }

  // =========================================================================
  // Private: ordered inbound message processing
  // =========================================================================

  /// 每条消息记着它是从哪一条连接（generation）收到的，ack 只发回那条连接。
  final List<(IncomingRelayMessage, int)> _messageQueue = [];
  bool _processingMessage = false;

  void _enqueueMessage(IncomingRelayMessage message, int generation) {
    _messageQueue.add((message, generation));
    _drainMessageQueue();
  }

  void _drainMessageQueue() {
    if (_processingMessage || _messageQueue.isEmpty) return;

    _processingMessage = true;
    final (message, generation) = _messageQueue.removeAt(0);

    Future<void> result;
    try {
      result = onMessage(message);
    } catch (_) {
      result = Future<void>.error('onMessage threw synchronously');
    }

    unawaited(result.then((_) {
      _processingMessage = false;
      if (_connectionActive && generation == _connectionGeneration) {
        _ackQueue.add(message.id);
        _flush();
      }
      _drainMessageQueue();
    }, onError: (_) {
      _processingMessage = false;
      _drainMessageQueue();
    }));
  }

  // =========================================================================
  // Private: helpers
  // =========================================================================

  /// 在限速以内把排着的帧发出去：先普通消息，再 ack，最后后台消息。
  void _flush() {
    if (_state != SessionLinkState.connected ||
        !_connectionActive ||
        _resumeTimer != null) {
      return;
    }
    _pruneRecentFrames();
    while (_recentFrames.length < maxQueuedFrames) {
      final message = _nextUnsent(background: false);
      if (message != null) {
        _sendMessage(message);
      } else if (_ackQueue.isNotEmpty) {
        final id = _ackQueue.removeAt(0);
        _sendFrame({'type': 'ack', 'id': id}, ackId: id);
      } else {
        final receipt = _nextUnsent(background: true);
        if (receipt == null) return;
        _sendMessage(receipt);
      }
    }
    // 额度用完：等最早的一帧过期
    _resumeAfter(rateWindow - (_clock() - _recentFrames.first.at));
  }

  _PendingMessage? _nextUnsent({required bool background}) {
    for (final message in _pending) {
      if (!message.sent && message.background == background) return message;
    }
    return null;
  }

  void _sendMessage(_PendingMessage message) {
    message.sent = true;
    _sendFrame({'type': 'msg', 'id': message.id, 'payload': message.payload});
  }

  /// 换连接或断开时调用：中继按连接限速，没发出的 ack 也只属于原来的连接。
  void _resetSending() {
    _recentFrames.clear();
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _rateLimited = false;
    _ackQueue.clear();
    for (final message in _pending) {
      message.sent = false;
    }
  }

  void _removePending(String id) {
    _pending.removeWhere((m) => m.id == id);
    _pendingIds.remove(id);
  }

  void _sendFrame(Map<String, dynamic> frame, {String? ackId}) {
    if (!_connectionActive) return;
    _recentFrames.add((at: _clock(), ackId: ackId));
    try {
      _connection?.send(jsonEncode(frame));
    } catch (_) {
      // connection may have closed; ignore
    }
  }

  void _setState(SessionLinkState newState) {
    if (_state == newState) return;
    _state = newState;
    _stateController.add(newState);
  }

  void _setPeerOnline(bool value) {
    if (_peerOnline == value) return;
    _peerOnline = value;
    _peerOnlineController.add(value);
  }
}
