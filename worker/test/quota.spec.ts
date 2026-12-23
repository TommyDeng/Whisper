// 防滥用：每日上限（QuotaDO）、按来源限速、已停用的旧房间接口。约定见 docs/relay-protocol.md。
import { runInDurableObject } from "cloudflare:test";
import { env, exports } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { allowClient, clientKey, quotaStub, uploadCharge } from "../src/quota";
import {
  DAILY_TURN_CREDENTIALS,
  DAILY_UPLOAD_BYTES,
  MIN_UPLOAD_CHARGE_BYTES,
} from "../src/relay_limits";
import { connect, randomId, registeredSession, request } from "./helpers";

const DAY_MS = 24 * 60 * 60 * 1000;

function from(ip?: string): Request {
  return new Request("http://example.com/", { headers: ip ? { "cf-connecting-ip": ip } : {} });
}

async function setUsage(usage: { turn?: number; upload?: number }): Promise<void> {
  await runInDurableObject(quotaStub(env), async (_instance, state) => {
    const day = Math.floor(Date.now() / DAY_MS);
    await state.storage.put("usage", { day, turn: 0, upload: 0, ...usage });
  });
}

async function usage(): Promise<{ turn: number; upload: number } | undefined> {
  return runInDurableObject(quotaStub(env), (_instance, state) => state.storage.get("usage"));
}

beforeEach(() => setUsage({}));

describe("每日上限", () => {
  it("用到上限为止，超过的不占用", async () => {
    const quota = quotaStub(env);
    const now = Date.now();
    expect(await quota.reserve("upload", DAILY_UPLOAD_BYTES - 1, now)).toBe(true);
    expect(await quota.reserve("upload", 2, now)).toBe(false);
    expect(await quota.reserve("upload", 1, now)).toBe(true);
    expect(await quota.reserve("turn", 1, now)).toBe(true);
  });

  it("第二天归零；退回占用不会减到负数", async () => {
    const quota = quotaStub(env);
    const now = Date.now();
    expect(await quota.reserve("turn", DAILY_TURN_CREDENTIALS, now)).toBe(true);
    expect(await quota.reserve("turn", 1, now)).toBe(false);
    expect(await quota.reserve("turn", 1, now + DAY_MS)).toBe(true);
    await quota.release("turn", 5, now + DAY_MS);
    expect((await usage())?.turn).toBe(0);
  });

  it("小块按下限计", () => {
    expect(uploadCharge(1)).toBe(MIN_UPLOAD_CHARGE_BYTES);
    expect(uploadCharge(MIN_UPLOAD_CHARGE_BYTES + 1)).toBe(MIN_UPLOAD_CHARGE_BYTES + 1);
  });

  it("TURN 凭据到上限：429 daily-quota-exceeded", async () => {
    const id = await registeredSession();
    const client = await connect(`/session/${id}?peer=a`);
    await client.next();
    await setUsage({ turn: DAILY_TURN_CREDENTIALS });
    const response = await request("/turn-credentials", false, { authorization: `Whisper ${id} a` });
    expect(response.status).toBe(429);
    expect(response.headers.get("cache-control")).toBe("no-store");
    expect(await response.json()).toEqual({ ok: false, error: "daily-quota-exceeded" });
    client.close();
  });

  it("上传到上限：413，不写入，也不占会话额度；重复的块退回占用", async () => {
    const session = await registeredSession();
    const headers = { authorization: `Whisper ${session} a` };
    const put = (fileId: string) =>
      exports.default.fetch(`http://example.com/file/${fileId}/0`, {
        method: "PUT",
        body: new Uint8Array([1, 2, 3]),
        headers,
      });

    const kept = "K".repeat(21) + randomId();
    expect((await put(kept)).status).toBe(201);
    expect((await put(kept)).status).toBe(409);
    expect((await usage())?.upload).toBe(MIN_UPLOAD_CHARGE_BYTES);

    await setUsage({ upload: DAILY_UPLOAD_BYTES });
    const refused = "R".repeat(21) + randomId();
    const response = await put(refused);
    expect(response.status).toBe(413);
    expect(await response.json()).toEqual({ ok: false, error: "daily-quota-exceeded" });
    expect(await env.FILES.head(`${refused}/0`)).toBeNull();
    expect(await env.FILES.head(`${refused}/owner`)).toBeNull();
    const held = await runInDurableObject(
      env.SESSIONS.get(env.SESSIONS.idFromName(session)),
      (_instance, state) => state.storage.get<{ files: Record<string, { bytes: number }> }>("file-usage"),
    );
    expect(held?.files[refused]?.bytes ?? 0).toBe(0);
    await env.FILES.delete([`${kept}/0`, `${kept}/owner`]);
  });
});

describe("按来源限速", () => {
  it("IPv4 用整个地址，IPv6 用 /64 前缀，没有来源地址时没有键", () => {
    expect(clientKey(from("203.0.113.7"))).toBe("203.0.113.7");
    expect(clientKey(from("2001:db8:1:2:3:4:5:6"))).toBe("2001:db8:1:2::/64");
    expect(clientKey(from("2001:DB8:1:0002::9"))).toBe("2001:db8:1:2::/64");
    expect(clientKey(from("2001:db8::9"))).toBe("2001:db8:0:0::/64");
    expect(clientKey(from("::1"))).toBe("0:0:0:0::/64");
    expect(clientKey(from())).toBeNull();
  });

  it("超过限速返回 false；没有来源地址时不限", async () => {
    const keys: string[] = [];
    const limiter = {
      limit: async ({ key }: { key: string }) => ({ success: keys.push(key) <= 1 }),
    } as unknown as RateLimit;
    expect(await allowClient(limiter, from("203.0.113.7"))).toBe(true);
    expect(await allowClient(limiter, from("203.0.113.7"))).toBe(false);
    expect(await allowClient(limiter, from())).toBe(true);
    expect(keys).toEqual(["203.0.113.7", "203.0.113.7"]);
  });

  it("同一来源反复取 TURN 凭据：429 rate-limited，别的来源不受影响", async () => {
    const id = randomId();
    const ask = (ip: string) =>
      request("/turn-credentials", false, {
        authorization: `Whisper ${id} a`,
        "cf-connecting-ip": ip,
      });
    const statuses: number[] = [];
    for (let i = 0; i < 30; i++) {
      const response = await ask("203.0.113.50");
      statuses.push(response.status);
      await response.arrayBuffer();
    }
    expect(statuses[0]).toBe(403);
    expect(statuses).toContain(429);
    const other = await ask("203.0.113.51");
    expect(other.status).toBe(403);
    await other.arrayBuffer();
  });
});

describe("已停用的旧房间接口", () => {
  it("/ws/<room> 一律 404", async () => {
    const response = await request("/ws/abcd1234");
    expect(response.status).toBe(404);
    await response.arrayBuffer();
    const health = await request("/health", false);
    expect(await health.json()).toEqual({ ok: true, service: "whisper-relay" });
  });
});
