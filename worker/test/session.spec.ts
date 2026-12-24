// 验收测试：会话中继 SessionDO。协议见 docs/relay-protocol.md 第一节。
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import {
  MAX_PAYLOAD_CHARS,
  MAX_QUEUED_PER_PEER,
  OFFLINE_TTL_MS,
  RATE_LIMIT_MAX_FRAMES,
  isExpired,
} from "../src/relay_limits";
import { type Client, connect, randomId, registeredSession, request } from "./helpers";

function session(id: string, peer: "a" | "b"): Promise<Client> {
  return connect(`/session/${id}?peer=${peer}`);
}

function stubOf(id: string) {
  return env.SESSIONS.get(env.SESSIONS.idFromName(id));
}

describe("relay limits", () => {
  it("keeps offline messages for exactly seven days", () => {
    expect(OFFLINE_TTL_MS).toBe(604_800_000);
    expect(isExpired(1000, 1000 + OFFLINE_TTL_MS - 1)).toBe(false);
    expect(isExpired(1000, 1000 + OFFLINE_TTL_MS)).toBe(true);
  });
});

describe("session route", () => {
  it("validates the session id, the peer and the upgrade header", async () => {
    const short = await request("/session/short?peer=a");
    expect(short.status).toBe(400);
    await expect(short.json()).resolves.toEqual({ ok: false, error: "bad-session-id" });

    const id = randomId();
    const noPeer = await request(`/session/${id}`);
    expect(noPeer.status).toBe(400);
    await expect(noPeer.json()).resolves.toEqual({ ok: false, error: "bad-peer" });
    expect((await request(`/session/${id}?peer=c`)).status).toBe(400);

    expect((await request(`/session/${id}?peer=a`, false)).status).toBe(426);
  });
});

describe("会话登记", () => {
  it("没登记过的会话连不上，也不留下任何存储", async () => {
    const id = randomId();
    for (const peer of ["a", "b"]) {
      const response = await request(`/session/${id}?peer=${peer}`);
      expect(response.status).toBe(403);
      expect(await response.json()).toEqual({ ok: false, error: "not-registered" });
    }
    const size = await runInDurableObject(stubOf(id), async (_instance, state) =>
      (await state.storage.list()).size,
    );
    expect(size).toBe(0);
  });

  it("登记后两边都能连", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    const b = await session(id, "b");
    expect(await b.next()).toEqual({ type: "welcome", peer: "b", peerOnline: true });
    a.close();
    b.close();
  });

  it.each(["a", "b"])("登记制之前存过消息的会话照常能用（只有 seq:%s）", async (peer) => {
    const id = randomId();
    await runInDurableObject(stubOf(id), (_instance, state) => state.storage.put(`seq:${peer}`, 3));
    const a = await session(id, "a");
    expect(await a.next()).toEqual({ type: "welcome", peer: "a", peerOnline: false });
    a.close();
  });
});

describe("session relay", () => {
  it("welcomes both peers and reports presence", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    expect(await a.next()).toEqual({ type: "welcome", peer: "a", peerOnline: false });

    const b = await session(id, "b");
    expect(await b.next()).toEqual({ type: "welcome", peer: "b", peerOnline: true });
    expect(await a.next()).toEqual({ type: "peer-online" });

    b.close();
    expect(await a.next()).toEqual({ type: "peer-offline" });
    a.close();
  });

  it("forwards a message to an online peer, and reports delivery on ack", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();
    const b = await session(id, "b");
    await b.next();

    const before = Date.now();
    a.send({ type: "msg", id: "m1", payload: "Y2lwaGVy", extra: "not forwarded" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "m1" });
    const received = await b.nextData();
    expect(received).toEqual({ type: "msg", id: "m1", payload: "Y2lwaGVy", ts: expect.any(Number) });
    expect(received.ts as number).toBeGreaterThanOrEqual(before - 1000);
    expect(received.ts as number).toBeLessThanOrEqual(Date.now() + 1000);

    b.send({ type: "ack", id: "m1" });
    expect(await a.nextData()).toEqual({ type: "delivered", id: "m1" });

    // 已确认的消息不会在重连时再投递
    b.close();
    const again = await session(id, "b");
    expect(await again.next()).toMatchObject({ type: "welcome", peer: "b" });
    await again.expectNothingPending();
    a.close();
    again.close();
  });

  it("queues messages for an offline peer in order and redelivers until acked", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();
    for (const mid of ["m1", "m2", "m3"]) {
      a.send({ type: "msg", id: mid, payload: `p-${mid}` });
      expect(await a.nextData()).toEqual({ type: "stored", id: mid });
    }

    const first = await session(id, "b");
    expect(await first.next()).toEqual({ type: "welcome", peer: "b", peerOnline: true });
    for (const mid of ["m1", "m2", "m3"]) {
      expect(await first.next()).toMatchObject({ type: "msg", id: mid, payload: `p-${mid}` });
    }
    first.close();

    // 没有 ack：重连后全部重新投递
    const second = await session(id, "b");
    await second.next();
    for (const mid of ["m1", "m2", "m3"]) {
      expect(await second.next()).toMatchObject({ type: "msg", id: mid });
    }
    second.send({ type: "ack", id: "m2" });
    await second.expectNothingPending();
    second.close();

    const third = await session(id, "b");
    await third.next();
    expect(await third.next()).toMatchObject({ type: "msg", id: "m1" });
    expect(await third.next()).toMatchObject({ type: "msg", id: "m3" });
    await third.expectNothingPending();
    a.close();
    third.close();
  });

  it("queues independently in each direction", async () => {
    const id = await registeredSession();
    const b = await session(id, "b");
    await b.next();
    b.send({ type: "msg", id: "from-b", payload: "to-a" });
    expect(await b.nextData()).toEqual({ type: "stored", id: "from-b" });
    b.close();

    const a = await session(id, "a");
    expect(await a.next()).toMatchObject({ type: "welcome", peer: "a" });
    expect(await a.nextData()).toMatchObject({ type: "msg", id: "from-b", payload: "to-a" });
    a.send({ type: "msg", id: "from-a", payload: "to-b" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "from-a" });
    a.close();

    const again = await session(id, "b");
    await again.next();
    expect(await again.nextData()).toMatchObject({ type: "msg", id: "from-a", payload: "to-b" });
    await again.expectNothingPending();
    again.close();
  });

  it("does not let the sender ack away its own message", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();
    a.send({ type: "msg", id: "m1", payload: "x" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "m1" });
    a.send({ type: "ack", id: "m1" });
    a.send({ type: "ack", id: "no-such-id" });
    await a.expectNothingPending();

    const b = await session(id, "b");
    await b.next();
    expect(await b.next()).toMatchObject({ type: "msg", id: "m1" });
    a.close();
    b.close();
  });

  it("does not enqueue a resent id twice", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();
    a.send({ type: "msg", id: "dup", payload: "x" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "dup" });
    a.send({ type: "msg", id: "dup", payload: "x" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "dup" });

    const b = await session(id, "b");
    await b.next();
    expect(await b.next()).toMatchObject({ type: "msg", id: "dup" });
    await b.expectNothingPending();
    a.close();
    b.close();
  });

  it("forwards ephemeral messages without storing them", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();

    a.send({ type: "msg", id: "e1", payload: "offer", ephemeral: true });
    expect(await a.nextData()).toEqual({ type: "dropped", id: "e1" });

    const b = await session(id, "b");
    await b.next();
    await b.expectNothingPending();

    a.send({ type: "msg", id: "e2", payload: "offer", ephemeral: true });
    expect(await b.nextData()).toEqual({
      type: "msg",
      id: "e2",
      payload: "offer",
      ts: expect.any(Number),
    });
    await a.expectNothingPending();

    b.close();
    const again = await session(id, "b");
    await again.next();
    await again.expectNothingPending();
    a.close();
    again.close();
  });

  it("rejects malformed frames without closing the connection", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();

    a.send("{");
    expect(await a.next()).toEqual({ type: "error", error: "invalid-json" });
    a.send("[]");
    expect(await a.next()).toEqual({ type: "error", error: "expected-object" });
    a.send({ type: "nope" });
    expect(await a.next()).toEqual({ type: "error", error: "unknown-type" });

    a.send({ type: "msg", id: "has space", payload: "x" });
    expect(await a.next()).toEqual({ type: "error", error: "bad-id", id: "has space" });
    a.send({ type: "msg", id: 7, payload: "x" });
    expect(await a.next()).toEqual({ type: "error", error: "bad-id" });
    a.send({ type: "msg", id: "m1" });
    expect(await a.next()).toEqual({ type: "error", error: "bad-payload", id: "m1" });
    a.send({ type: "msg", id: "m1", payload: "" });
    expect(await a.next()).toEqual({ type: "error", error: "bad-payload", id: "m1" });
    a.send({ type: "msg", id: "m1", payload: "a".repeat(MAX_PAYLOAD_CHARS + 1) });
    expect(await a.next()).toEqual({ type: "error", error: "too-large", id: "m1" });
    a.send({ type: "ack", id: 7 });
    expect(await a.next()).toEqual({ type: "error", error: "bad-id" });

    // 最大长度的 payload 可以通过
    a.send({ type: "msg", id: "big", payload: "a".repeat(MAX_PAYLOAD_CHARS) });
    expect(await a.next()).toEqual({ type: "stored", id: "big" });

    // 上面被拒绝的帧都没有入队
    const b = await session(id, "b");
    await b.next();
    expect(await b.next()).toMatchObject({ type: "msg", id: "big" });
    await b.expectNothingPending();
    a.close();
    b.close();
  });

  it("replaces an older connection of the same peer without announcing it offline", async () => {
    const id = await registeredSession();
    const b = await session(id, "b");
    await b.next();
    const first = await session(id, "a");
    await first.next();
    expect(await b.next()).toEqual({ type: "peer-online" });

    const second = await session(id, "a");
    expect(await second.next()).toEqual({ type: "welcome", peer: "a", peerOnline: true });
    expect(await first.closed).toMatchObject({ code: 4001 });

    const seen = await b.drain(300);
    expect(seen.filter((frame) => frame.type === "peer-offline")).toEqual([]);

    // 新连接正常工作
    second.send({ type: "msg", id: "m1", payload: "x" });
    expect(await b.nextData()).toMatchObject({ type: "msg", id: "m1" });
    second.close();
    b.close();
  });

  it("rate-limits frames per connection", async () => {
    const id = await registeredSession();
    const a = await session(id, "a");
    await a.next();
    const total = RATE_LIMIT_MAX_FRAMES + 10;
    for (let i = 0; i < total; i += 1) a.send({ type: "nope" });
    let handled = 0;
    let limited = 0;
    for (let i = 0; i < total; i += 1) {
      const frame = await a.next();
      if (frame.error === "unknown-type") handled += 1;
      else if (frame.error === "rate-limited") limited += 1;
    }
    expect(handled).toBe(RATE_LIMIT_MAX_FRAMES);
    expect(limited).toBe(10);
    a.close();
  });

  it("counts malformed frames toward the rate limit", async () => {
    const a = await session(await registeredSession(), "a");
    await a.next();
    for (let i = 0; i < RATE_LIMIT_MAX_FRAMES; i += 1) a.send(i % 2 === 0 ? "{" : { type: "nope" });
    a.send({ type: "nope" });
    for (let i = 0; i < RATE_LIMIT_MAX_FRAMES; i += 1) {
      expect(await a.next()).toMatchObject({ type: "error", error: i % 2 === 0 ? "invalid-json" : "unknown-type" });
    }
    expect(await a.next()).toEqual({ type: "error", error: "rate-limited" });
    a.close();
  });

  it("answers heartbeats even when the connection is rate-limited", async () => {
    const a = await session(await registeredSession(), "a");
    await a.next();
    for (let i = 0; i <= RATE_LIMIT_MAX_FRAMES; i += 1) a.send({ type: "nope" });
    for (let i = 0; i <= RATE_LIMIT_MAX_FRAMES; i += 1) await a.next();
    // 必须和客户端发的文本一字不差，否则平台不会自动回复
    a.send('{"type":"ping"}');
    expect(await a.next()).toEqual({ type: "pong" });
    a.close();
  });

  it("enforces the queue limit and frees a slot on ack", async () => {
    const id = await registeredSession();
    await runInDurableObject(stubOf(id), async (_instance, state) => {
      for (let start = 1; start <= MAX_QUEUED_PER_PEER; start += 100) {
        const batch: Record<string, unknown> = {};
        for (let seq = start; seq < start + 100; seq += 1) {
          batch[`q:b:${String(seq).padStart(12, "0")}`] = { id: `m${seq}`, payload: "x", ts: Date.now() };
        }
        await state.storage.put(batch);
      }
      await state.storage.put("seq:b", MAX_QUEUED_PER_PEER);
    });
    const a = await session(id, "a");
    await a.next();
    a.send({ type: "msg", id: "extra", payload: "y" });
    expect(await a.nextData()).toEqual({ type: "error", error: "queue-full", id: "extra" });
    a.send({ type: "msg", id: "m7", payload: "x" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "m7" });

    const b = await session(id, "b");
    await b.next();
    for (let seq = 1; seq <= MAX_QUEUED_PER_PEER; seq += 1) {
      expect(await b.next()).toMatchObject({ type: "msg", id: `m${seq}` });
    }
    b.send({ type: "ack", id: "m7" });
    expect(await a.nextData()).toEqual({ type: "delivered", id: "m7" });
    a.send({ type: "msg", id: "extra", payload: "y" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "extra" });
    expect(await b.nextData()).toMatchObject({ type: "msg", id: "extra" });
    a.close();
    b.close();
  });

  it("rebuilds its queue index after hibernation, on connections that stayed open", async () => {
    const id = await registeredSession();
    const stub = stubOf(id);
    // 休眠只丢内存，连接和存储都在
    const hibernate = () =>
      runInDurableObject(stub, (instance) => {
        (instance as unknown as { queues: Map<string, unknown> }).queues.clear();
      });
    const a = await session(id, "a");
    const b = await session(id, "b");
    await b.next();
    a.send({ type: "msg", id: "m1", payload: "x" });
    a.send({ type: "msg", id: "m2", payload: "x" });
    await b.nextData();
    await b.nextData();
    await a.drain();

    await hibernate();
    a.send({ type: "msg", id: "m1", payload: "x" }); // 重发，不能再入队
    expect(await a.nextData()).toEqual({ type: "stored", id: "m1" });
    await b.expectNothingPending();

    await hibernate();
    b.send({ type: "ack", id: "m1" });
    expect(await a.nextData()).toEqual({ type: "delivered", id: "m1" });

    await hibernate();
    a.send({ type: "msg", id: "m3", payload: "x" }); // 接着编号，不能覆盖 m2
    expect(await a.nextData()).toEqual({ type: "stored", id: "m3" });
    const again = await session(id, "b");
    expect(await again.next()).toMatchObject({ type: "welcome" });
    expect(await again.next()).toMatchObject({ type: "msg", id: "m2" });
    expect(await again.next()).toMatchObject({ type: "msg", id: "m3" });
    a.close();
    again.close();
  });

  it("removes more expired messages than one storage call can delete", async () => {
    const id = await registeredSession();
    const stub = stubOf(id);
    await runInDurableObject(stub, async (_instance, state) => {
      const ts = Date.now() - OFFLINE_TTL_MS - 1000;
      for (let seq = 1; seq <= 300; seq += 1) {
        await state.storage.put(`q:a:${String(seq).padStart(12, "0")}`, { id: `m${seq}`, payload: "x", ts });
      }
    });
    const b = await session(id, "b");
    await b.next();
    const left = await runInDurableObject(stub, async (_instance, state) => ({
      entries: (await state.storage.list({ prefix: "q:" })).size,
      alarm: await state.storage.getAlarm(),
    }));
    expect(left).toEqual({ entries: 0, alarm: null });
    b.close();
  });

  it("keeps the alarm at the oldest message and sets it again for what is left", async () => {
    const id = await registeredSession();
    const stub = stubOf(id);
    const a = await session(id, "a");
    await a.next();
    const alarmOf = () => runInDurableObject(stub, (_instance, state) => state.storage.getAlarm());
    a.send({ type: "msg", id: "m1", payload: "x" });
    await a.nextData();
    const first = await alarmOf();
    a.send({ type: "msg", id: "m2", payload: "x" });
    await a.nextData();
    expect(await alarmOf()).toBe(first);
    // alarm 提前触发也不会删没过期的，并为剩下的重新设好
    expect(await runDurableObjectAlarm(stub)).toBe(true);
    expect(await alarmOf()).toBe(first);
    const b = await session(id, "b");
    await b.next();
    expect(await b.next()).toMatchObject({ id: "m1" });
    expect(await b.next()).toMatchObject({ id: "m2" });
    a.close();
    b.close();
  });

  it("drops expired messages when a peer connects", async () => {
    const id = await registeredSession();
    const stub = stubOf(id);
    const expiredKey = "q:b:000000000000";
    await runInDurableObject(stub, async (_instance, state) => {
      await state.storage.put(expiredKey, {
        id: "old",
        payload: "x",
        ts: Date.now() - OFFLINE_TTL_MS - 1000,
      });
    });

    const a = await session(id, "a");
    await a.next();
    a.send({ type: "msg", id: "fresh", payload: "y" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "fresh" });

    const b = await session(id, "b");
    await b.next();
    expect(await b.next()).toMatchObject({ type: "msg", id: "fresh" });
    await b.expectNothingPending();

    const leftover = await runInDurableObject(stub, (_instance, state) =>
      state.storage.get(expiredKey),
    );
    expect(leftover).toBeUndefined();
    a.close();
    b.close();
  });

  it("stores queue entries in the documented layout and purges them from an alarm", async () => {
    const id = await registeredSession();
    const stub = stubOf(id);
    const a = await session(id, "a");
    await a.next();
    const before = Date.now();
    a.send({ type: "msg", id: "m1", payload: "x" });
    expect(await a.nextData()).toEqual({ type: "stored", id: "m1" });
    a.close();

    const { entries, alarm } = await runInDurableObject(stub, async (_instance, state) => ({
      entries: [...(await state.storage.list<{ id: string; payload: string; ts: number }>({ prefix: "q:b:" }))],
      alarm: await state.storage.getAlarm(),
    }));
    expect(entries).toHaveLength(1);
    expect(entries[0][0]).toMatch(/^q:b:\d{12}$/);
    expect(entries[0][1]).toEqual({ id: "m1", payload: "x", ts: expect.any(Number) });
    expect(alarm).not.toBeNull();
    expect(alarm as number).toBeGreaterThan(before);
    expect(alarm as number).toBeLessThanOrEqual(Date.now() + OFFLINE_TTL_MS + 1000);

    // 把这条消息改成已过期，然后立即触发 alarm
    await runInDurableObject(stub, async (_instance, state) => {
      await state.storage.put(entries[0][0], {
        ...entries[0][1],
        ts: Date.now() - OFFLINE_TTL_MS - 1000,
      });
    });
    expect(await runDurableObjectAlarm(stub)).toBe(true);
    const remaining = await runInDurableObject(stub, async (_instance, state) =>
      (await state.storage.list({ prefix: "q:b:" })).size,
    );
    expect(remaining).toBe(0);
  });
});
