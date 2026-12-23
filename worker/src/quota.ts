import { DurableObject } from "cloudflare:workers";
import { DAILY_TURN_CREDENTIALS, DAILY_UPLOAD_BYTES, MIN_UPLOAD_CHARGE_BYTES } from "./relay_limits";

// 整个中继共用的每日上限，以及按来源地址限速用的键。约定见 docs/relay-protocol.md 的“防滥用”。
// 会话 ID 由客户端自己生成，中继分不清是不是真的配对过，所以按会话的限制挡不住换着 ID 来的人。

export type QuotaKind = "turn" | "upload";

type DayUsage = { day: number; turn: number; upload: number };

const USAGE_KEY = "usage";
const DAY_MS = 24 * 60 * 60 * 1000;
const DAILY_LIMIT: Record<QuotaKind, number> = {
  turn: DAILY_TURN_CREDENTIALS,
  upload: DAILY_UPLOAD_BYTES,
};

/** 全局只有一个实例。只存当天的两个总数，不存来源、会话或文件 ID。 */
export class QuotaDO extends DurableObject<Env> {
  /** 占用 amount；会超过当天上限时不占用并返回 false。按 UTC 日期归零。 */
  async reserve(kind: QuotaKind, amount: number, nowMs: number): Promise<boolean> {
    const usage = await this.today(nowMs);
    if (usage[kind] + amount > DAILY_LIMIT[kind]) return false;
    usage[kind] += amount;
    await this.ctx.storage.put(USAGE_KEY, usage);
    return true;
  }

  /** 退回没有用上的占用。 */
  async release(kind: QuotaKind, amount: number, nowMs: number): Promise<void> {
    const usage = await this.today(nowMs);
    usage[kind] = Math.max(0, usage[kind] - amount);
    await this.ctx.storage.put(USAGE_KEY, usage);
  }

  private async today(nowMs: number): Promise<DayUsage> {
    const day = Math.floor(nowMs / DAY_MS);
    const stored = await this.ctx.storage.get<DayUsage>(USAGE_KEY);
    return stored && stored.day === day ? stored : { day, turn: 0, upload: 0 };
  }
}

export function quotaStub(env: Pick<Env, "QUOTA">) {
  return env.QUOTA.get(env.QUOTA.idFromName("global"));
}

/** 一个密文块计入每日上传量的字节数：小块按下限计，免得用大量小块刷写入次数。 */
export function uploadCharge(bytes: number): number {
  return Math.max(bytes, MIN_UPLOAD_CHARGE_BYTES);
}

/**
 * 按来源限速用的键：IPv4 用整个地址，IPv6 用 /64 前缀（一条宽带通常拿到整个 /64，
 * 按单个地址算等于没限）。没有来源地址（本地开发、测试）返回 null。
 */
export function clientKey(request: Request): string | null {
  const ip = request.headers.get("cf-connecting-ip");
  if (!ip) return null;
  if (!ip.includes(":")) return ip;
  const [head, tail] = ip.toLowerCase().split("::");
  const groups = head ? head.split(":") : [];
  if (tail !== undefined) {
    const rest = tail ? tail.split(":") : [];
    while (groups.length + rest.length < 8) groups.push("0");
    groups.push(...rest);
  }
  return `${groups.slice(0, 4).map((group) => group.replace(/^0+(?=.)/, "")).join(":")}::/64`;
}

/** 这个来源还在限速以内就返回 true。计数在 Cloudflare 的限速绑定里，Worker 不保存地址。 */
export async function allowClient(limiter: RateLimit, request: Request): Promise<boolean> {
  const key = clientKey(request);
  if (key === null) return true;
  return (await limiter.limit({ key })).success;
}
