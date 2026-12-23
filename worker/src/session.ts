import { DurableObject } from "cloudflare:workers";
import {
  FILE_ID,
  FILE_RATE_LIMIT_MAX_REQUESTS,
  FILE_RATE_LIMIT_WINDOW_MS,
  FILE_SESSION_QUOTA_BYTES,
  isExpired,
  MAX_FILE_CHUNK_BYTES,
  MAX_FRAME_CHARS,
  MAX_PAYLOAD_CHARS,
  MAX_QUEUED_PER_PEER,
  MESSAGE_ID,
  OFFLINE_TTL_MS,
  RATE_LIMIT_MAX_FRAMES,
  RATE_LIMIT_WINDOW_MS,
} from "./relay_limits";

type Peer = "a" | "b";

type QueueMessage = {
  id: string;
  payload: string;
  ts: number;
};

type Attachment = {
  peer: Peer;
  windowStart: number;
  count: number;
  replaced: boolean;
};

/** 某个接收方的队列在内存里的索引：消息 ID → 存储键，和最近用过的序号。 */
type QueueIndex = { keys: Map<string, string>; lastSeq: number };

const PEERS: readonly Peer[] = ["a", "b"];
const COUNTER_PREFIX = "seq:";
const QUEUE_PREFIX = "q:";
const FILE_USAGE_KEY = "file-usage";
const REGISTERED_KEY = "registered";

type FileQuotaState = {
  files: Record<string, { bytes: number; updatedAt: number }>;
  windowStart: number;
  count: number;
};

function emptyFileQuota(): FileQuotaState {
  return { files: {}, windowStart: 0, count: 0 };
}

function isFileQuotaState(value: unknown): value is FileQuotaState {
  if (!value || typeof value !== "object") return false;
  const record = value as Record<string, unknown>;
  if (typeof record.windowStart !== "number" || typeof record.count !== "number") return false;
  if (!record.files || typeof record.files !== "object") return false;
  return true;
}

function usageTotal(files: FileQuotaState["files"]): number {
  let total = 0;
  for (const entry of Object.values(files)) {
    if (entry && typeof entry.bytes === "number") total += entry.bytes;
  }
  return total;
}

function otherPeer(peer: Peer): Peer {
  return peer === "a" ? "b" : "a";
}

function sendJson(ws: WebSocket, value: Record<string, unknown>): void {
  if (ws.readyState !== WebSocket.OPEN) return;
  try {
    ws.send(JSON.stringify(value));
  } catch {
    // The socket may have closed between the readiness check and the send.
  }
}

function isQueueMessage(value: unknown): value is QueueMessage {
  if (!value || typeof value !== "object") return false;
  const record = value as Record<string, unknown>;
  return (
    typeof record.id === "string" &&
    typeof record.payload === "string" &&
    typeof record.ts === "number"
  );
}

function attachmentOf(ws: WebSocket): Attachment | null {
  const value = ws.deserializeAttachment();
  if (!value || typeof value !== "object") return null;
  const record = value as Record<string, unknown>;
  const peer = record.peer;
  if (peer !== "a" && peer !== "b") return null;
  return {
    peer,
    windowStart: typeof record.windowStart === "number" ? record.windowStart : 0,
    count: typeof record.count === "number" ? record.count : 0,
    replaced: record.replaced === true,
  };
}

function allowFrame(ws: WebSocket): boolean {
  const current = attachmentOf(ws);
  if (!current) return false;

  const now = Date.now();
  let windowStart = current.windowStart;
  let count = current.count;
  if (now - windowStart >= RATE_LIMIT_WINDOW_MS) {
    windowStart = now;
    count = 0;
  }
  if (count >= RATE_LIMIT_MAX_FRAMES) return false;

  count += 1;
  ws.serializeAttachment({ ...current, windowStart, count });
  return true;
}

export class SessionDO extends DurableObject<Env> {
  // 只为省掉每帧扫一遍存储：休眠或重启后就没了，用到时从存储重建。
  private readonly queues = new Map<Peer, QueueIndex>();
  private registered = false;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    // 心跳由平台直接回复，不唤醒休眠中的 DO。只认和客户端发的一字不差的文本。
    ctx.setWebSocketAutoResponse(
      new WebSocketRequestResponsePair('{"type":"ping"}', '{"type":"pong"}'),
    );
  }

  /** 会话是否登记过。没登记的不给用任何功能，见 docs/relay-protocol.md 的“防滥用”。 */
  async isRegistered(): Promise<boolean> {
    if (this.registered) return true;
    // 登记制之前就在用的会话没有标记，但只要存过消息就有序号，一样算登记过。
    const found = await this.ctx.storage.get([
      REGISTERED_KEY,
      ...PEERS.map((peer) => `${COUNTER_PREFIX}${peer}`),
    ]);
    this.registered = found.size > 0;
    return this.registered;
  }

  /** 登记这个会话。只由 InviteDO 在邀请人批准配对时调用。 */
  async register(): Promise<void> {
    await this.ctx.storage.put(REGISTERED_KEY, true);
    this.registered = true;
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    // 文件接口的内部记账请求，只由 Worker 通过 DO 绑定发起，不对外暴露。
    if (request.method === "POST" && url.pathname === "/file-auth") {
      return this.authorizeFile(request);
    }
    if (request.method === "POST" && url.pathname === "/turn-auth") {
      return this.authorizeTurn(request);
    }
    const peerParam = url.searchParams.get("peer");
    if (peerParam !== "a" && peerParam !== "b") {
      return Response.json({ ok: false, error: "bad-peer" }, { status: 400 });
    }
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("expected websocket", { status: 426 });
    }
    if (!(await this.isRegistered())) {
      return Response.json({ ok: false, error: "not-registered" }, { status: 403 });
    }
    const peer: Peer = peerParam;

    // The newest connection for a peer wins; mark the old one so its close
    // handler knows not to announce peer-offline.
    for (const ws of this.ctx.getWebSockets()) {
      const current = attachmentOf(ws);
      if (current && current.peer === peer && !current.replaced) {
        ws.serializeAttachment({ ...current, replaced: true });
        try {
          ws.close(4001, "replaced");
        } catch {
          // The socket may already be closing.
        }
      }
    }

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];
    this.ctx.acceptWebSocket(server);

    const now = Date.now();
    server.serializeAttachment({ peer, windowStart: now, count: 0, replaced: false });

    const other = otherPeer(peer);
    const otherOnline = this.onlinePeers(other).length > 0;
    sendJson(server, { type: "welcome", peer, peerOnline: otherOnline });

    const pending = await this.reloadQueues(now);
    await this.purgeExpiredFileUsage(now);
    for (const queued of pending[peer]) {
      sendJson(server, { type: "msg", id: queued.id, payload: queued.payload, ts: queued.ts });
    }

    if (otherOnline) {
      for (const ws of this.onlinePeers(other)) {
        sendJson(ws, { type: "peer-online" });
      }
    }

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    // 每一帧都计入限速，包括格式错误的帧。
    if (!allowFrame(ws)) {
      sendJson(ws, { type: "error", error: "rate-limited" });
      return;
    }
    if (typeof message !== "string") {
      sendJson(ws, { type: "error", error: "invalid-json" });
      return;
    }
    if (message.length > MAX_FRAME_CHARS) {
      sendJson(ws, { type: "error", error: "too-large" });
      return;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(message);
    } catch {
      sendJson(ws, { type: "error", error: "invalid-json" });
      return;
    }
    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
      sendJson(ws, { type: "error", error: "expected-object" });
      return;
    }

    const record = parsed as Record<string, unknown>;
    const type = record.type;
    if (type !== "ping" && type !== "msg" && type !== "ack") {
      sendJson(ws, { type: "error", error: "unknown-type" });
      return;
    }


    if (type === "ping") {
      sendJson(ws, { type: "pong" });
      return;
    }

    const attachment = attachmentOf(ws);
    if (!attachment) return;
    const peer = attachment.peer;

    if (type === "ack") {
      const id = record.id;
      if (typeof id !== "string") {
        sendJson(ws, { type: "error", error: "bad-id" });
        return;
      }
      const queue = await this.queueOf(peer);
      const key = queue.keys.get(id);
      if (key === undefined) return;
      queue.keys.delete(id);
      await this.ctx.storage.delete(key);
      for (const target of this.onlinePeers(otherPeer(peer))) {
        sendJson(target, { type: "delivered", id });
      }
      return;
    }

    const id = record.id;
    if (typeof id !== "string") {
      sendJson(ws, { type: "error", error: "bad-id" });
      return;
    }
    if (!MESSAGE_ID.test(id)) {
      sendJson(ws, { type: "error", error: "bad-id", id });
      return;
    }

    const payload = record.payload;
    if (typeof payload !== "string") {
      sendJson(ws, { type: "error", error: "bad-payload", id });
      return;
    }
    if (payload.length === 0) {
      sendJson(ws, { type: "error", error: "bad-payload", id });
      return;
    }
    if (payload.length > MAX_PAYLOAD_CHARS) {
      sendJson(ws, { type: "error", error: "too-large", id });
      return;
    }

    const now = Date.now();
    const other = otherPeer(peer);
    if (record.ephemeral === true) {
      const online = this.onlinePeers(other);
      if (online.length > 0) {
        for (const target of online) {
          sendJson(target, { type: "msg", id, payload, ts: now });
        }
      } else {
        sendJson(ws, { type: "dropped", id });
      }
      return;
    }

    const queue = await this.queueOf(other);
    if (queue.keys.has(id)) {
      sendJson(ws, { type: "stored", id });
      return;
    }
    if (queue.keys.size >= MAX_QUEUED_PER_PEER) {
      sendJson(ws, { type: "error", error: "queue-full", id });
      return;
    }

    queue.lastSeq += 1;
    const key = this.queueKey(other, queue.lastSeq);
    queue.keys.set(id, key);
    await this.ctx.storage.put({
      [`${COUNTER_PREFIX}${other}`]: queue.lastSeq,
      [key]: { id, payload, ts: now },
    });
    await this.ensureAlarm(now);

    sendJson(ws, { type: "stored", id });
    for (const target of this.onlinePeers(other)) {
      sendJson(target, { type: "msg", id, payload, ts: now });
    }
  }

  async webSocketClose(ws: WebSocket): Promise<void> {
    const attachment = attachmentOf(ws);
    if (!attachment || attachment.replaced) return;

    const stillConnected = this.onlinePeers(attachment.peer).some(
      (candidate) => candidate !== ws,
    );
    if (stillConnected) return;

    for (const target of this.onlinePeers(otherPeer(attachment.peer))) {
      sendJson(target, { type: "peer-offline" });
    }
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    try {
      ws.close(1011, "error");
    } catch {
      // The socket may already be closing.
    }
  }

  async alarm(): Promise<void> {
    const now = Date.now();
    await this.reloadQueues(now);
    await this.purgeExpiredFileUsage(now);
  }

  private onlinePeers(peer: Peer): WebSocket[] {
    return this.ctx.getWebSockets().filter((ws) => {
      const attachment = attachmentOf(ws);
      return (
        attachment !== null &&
        attachment.peer === peer &&
        !attachment.replaced &&
        ws.readyState === WebSocket.OPEN
      );
    });
  }

  private queueKey(peer: Peer, seq: number): string {
    return `${QUEUE_PREFIX}${peer}:${String(seq).padStart(12, "0")}`;
  }

  /** 内存里有索引就直接用，没有就从存储重建。 */
  private async queueOf(peer: Peer): Promise<QueueIndex> {
    const cached = this.queues.get(peer);
    if (cached) return cached;
    await this.reloadQueues(Date.now());
    return this.queues.get(peer)!;
  }

  /** 从存储重读两个方向的队列：删掉过期的，重建索引，返回剩下的消息（按入队顺序）。 */
  private async reloadQueues(now: number): Promise<Record<Peer, QueueMessage[]>> {
    const pending: Record<Peer, QueueMessage[]> = { a: [], b: [] };
    const expired: string[] = [];
    let earliest = Infinity;
    for (const peer of PEERS) {
      const prefix = `${QUEUE_PREFIX}${peer}:`;
      const counter = await this.ctx.storage.get<number>(`${COUNTER_PREFIX}${peer}`);
      const index: QueueIndex = {
        keys: new Map(),
        lastSeq: typeof counter === "number" && Number.isFinite(counter) ? counter : 0,
      };
      for (const [key, value] of await this.ctx.storage.list<QueueMessage>({ prefix })) {
        if (!isQueueMessage(value)) continue;
        if (isExpired(value.ts, now)) {
          expired.push(key);
          continue;
        }
        index.keys.set(value.id, key);
        pending[peer].push(value);
        earliest = Math.min(earliest, value.ts);
      }
      this.queues.set(peer, index);
    }
    // 一次最多删 128 个键
    for (let i = 0; i < expired.length; i += 128) {
      await this.ctx.storage.delete(expired.slice(i, i + 128));
    }
    if (Number.isFinite(earliest)) await this.ensureAlarm(earliest);
    return pending;
  }

  /**
   * 保证有一个不晚于 storedAt 那条消息过期时刻的 alarm。消息按时间先后入队，已经设好的
   * 只会更早，不用改；确认完也不取消，到时没东西可清就不再设。
   */
  private async ensureAlarm(storedAt: number): Promise<void> {
    if ((await this.ctx.storage.getAlarm()) === null) {
      await this.ctx.storage.setAlarm(storedAt + OFFLINE_TTL_MS);
    }
  }

  /** 内部接口：确认该 peer 当前在线。只由 Worker 通过 DO 绑定发起。 */
  private async authorizeTurn(request: Request): Promise<Response> {
    let parsed: unknown;
    try {
      parsed = await request.json();
    } catch {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }
    if (!parsed || typeof parsed !== "object") {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }
    const peer = (parsed as { peer?: unknown }).peer;
    if (peer !== "a" && peer !== "b") {
      return Response.json({ ok: false, error: "bad-peer" }, { status: 400 });
    }
    if (this.onlinePeers(peer).length === 0) {
      return Response.json({ ok: false, error: "forbidden" }, { status: 403 });
    }
    return Response.json({ ok: true });
  }

  /** 文件接口内部记账：按会话限速并维护当前占用。约定见 docs/file-relay.md。 */
  private async authorizeFile(request: Request): Promise<Response> {
    let parsed: unknown;
    try {
      parsed = await request.json();
    } catch {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }
    if (!parsed || typeof parsed !== "object") {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }
    const record = parsed as Record<string, unknown>;
    const fileId = record.fileId;
    const op = record.op;
    const bytes = record.bytes;
    const nowMs = record.nowMs;
    if (typeof fileId !== "string" || !FILE_ID.test(fileId)) {
      return Response.json({ ok: false, error: "bad-file-id" }, { status: 400 });
    }
    if (op !== "put" && op !== "get" && op !== "delete") {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }
    if (typeof bytes !== "number" || !Number.isInteger(bytes) || Math.abs(bytes) > MAX_FILE_CHUNK_BYTES) {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }
    if (typeof nowMs !== "number" || !Number.isFinite(nowMs)) {
      return Response.json({ ok: false, error: "bad-request" }, { status: 400 });
    }

    const state = await this.purgeExpiredFileUsage(nowMs);
    let windowStart = state.windowStart;
    let count = state.count;
    if (nowMs - windowStart >= FILE_RATE_LIMIT_WINDOW_MS) {
      windowStart = nowMs;
      count = 0;
    }
    if (count >= FILE_RATE_LIMIT_MAX_REQUESTS) {
      await this.ctx.storage.put(FILE_USAGE_KEY, { files: state.files, windowStart, count });
      return Response.json({ ok: false, error: "rate-limited" }, { status: 429 });
    }
    count += 1;

    const files = { ...state.files };
    if (op === "put" && bytes !== 0) {
      const current = files[fileId]?.bytes ?? 0;
      const next = current + bytes;
      const others = usageTotal(files) - current;
      if (bytes > 0 && others + Math.max(next, 0) > FILE_SESSION_QUOTA_BYTES) {
        await this.ctx.storage.put(FILE_USAGE_KEY, { files: state.files, windowStart, count });
        return Response.json({ ok: false, error: "quota-exceeded" }, { status: 413 });
      }
      if (next <= 0) {
        delete files[fileId];
      } else {
        files[fileId] = { bytes: next, updatedAt: nowMs };
      }
    } else if (op === "delete") {
      delete files[fileId];
    }

    await this.ctx.storage.put(FILE_USAGE_KEY, { files, windowStart, count });
    return Response.json({ ok: true });
  }

  private async purgeExpiredFileUsage(now: number): Promise<FileQuotaState> {
    const stored = await this.ctx.storage.get<unknown>(FILE_USAGE_KEY);
    const state = isFileQuotaState(stored) ? stored : emptyFileQuota();
    const files: FileQuotaState["files"] = {};
    let changed = false;
    for (const [fileId, entry] of Object.entries(state.files)) {
      if (!entry || typeof entry.bytes !== "number" || typeof entry.updatedAt !== "number") {
        changed = true;
        continue;
      }
      if (isExpired(entry.updatedAt, now)) {
        changed = true;
        continue;
      }
      files[fileId] = entry;
    }
    const next = { files, windowStart: state.windowStart, count: state.count };
    if (changed) await this.ctx.storage.put(FILE_USAGE_KEY, next);
    return next;
  }
}

export type FileAuthResult = { ok: true } | { ok: false; error: string; status: number };

/** 向对应会话的 Durable Object 记账。只从 Worker 内部调用。 */
export async function authorizeSessionFile(
  sessions: DurableObjectNamespace<SessionDO>,
  sessionId: string,
  input: { fileId: string; op: "put" | "get" | "delete"; bytes: number; nowMs: number },
): Promise<FileAuthResult> {
  const stub = sessions.get(sessions.idFromName(sessionId));
  const response = await stub.fetch(
    new Request("https://session/file-auth", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(input),
    }),
  );
  let body: unknown;
  try {
    body = await response.json();
  } catch {
    return { ok: false, error: "failed", status: 502 };
  }
  if (response.ok && body && typeof body === "object" && (body as { ok?: unknown }).ok === true) {
    return { ok: true };
  }
  const error =
    body && typeof body === "object" && typeof (body as { error?: unknown }).error === "string"
      ? (body as { error: string }).error
      : "failed";
  return { ok: false, error, status: response.status || 502 };
}

export type TurnAuthResult = { ok: true } | { ok: false; error: string; status: number };

/** 确认该会话的这个 peer 当前在线。只从 Worker 内部调用。 */
export async function authorizeSessionTurn(
  sessions: DurableObjectNamespace<SessionDO>,
  sessionId: string,
  peer: "a" | "b",
): Promise<TurnAuthResult> {
  const stub = sessions.get(sessions.idFromName(sessionId));
  const response = await stub.fetch(
    new Request("https://session/turn-auth", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ peer }),
    }),
  );
  let body: unknown;
  try {
    body = await response.json();
  } catch {
    return { ok: false, error: "failed", status: 502 };
  }
  if (response.ok && body && typeof body === "object" && (body as { ok?: unknown }).ok === true) {
    return { ok: true };
  }
  const error =
    body && typeof body === "object" && typeof (body as { error?: unknown }).error === "string"
      ? (body as { error: string }).error
      : "failed";
  return { ok: false, error, status: response.status || 502 };
}
