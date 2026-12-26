import { TrafficBucket } from '../vpn/VpnFiles';

const HOUR_MS: number = 3600000;

export enum TrafficRange {
  Live,
  Today,
  Week,
  Month
}

export interface UsagePoint {
  at: number;
  up: number;
  down: number;
}

export interface UsageSummary {
  points: UsagePoint[];
  up: number;
  down: number;
  hasRecords: boolean;
}

export function summarizeUsage(history: TrafficBucket[], range: TrafficRange, now: number): UsageSummary {
  const summary: UsageSummary = { points: [], up: 0, down: 0, hasRecords: false };
  const date = new Date(now);
  const today = date.setHours(0, 0, 0, 0);
  const byTime = new Map<number, UsagePoint>();
  if (range === TrafficRange.Today) {
    for (let at = Math.ceil(today / HOUR_MS) * HOUR_MS; at <= now; at += HOUR_MS) {
      const point: UsagePoint = { at, up: 0, down: 0 };
      summary.points.push(point);
      byTime.set(at, point);
    }
  } else {
    const days = range === TrafficRange.Week ? 7 : 31;
    for (let offset = 1 - days; offset <= 0; offset++) {
      date.setTime(now);
      date.setDate(date.getDate() + offset);
      const at = date.setHours(0, 0, 0, 0);
      const point: UsagePoint = { at, up: 0, down: 0 };
      summary.points.push(point);
      byTime.set(at, point);
    }
  }
  for (const bucket of history) {
    if (!Number.isFinite(bucket.at) || bucket.at > now) {
      continue;
    }
    let at = Math.floor(bucket.at / HOUR_MS) * HOUR_MS;
    if (range !== TrafficRange.Today) {
      date.setTime(bucket.at);
      at = date.setHours(0, 0, 0, 0);
    }
    const point = byTime.get(at);
    if (point !== undefined) {
      const up = Number.isFinite(bucket.up) ? Math.max(0, bucket.up) : 0;
      const down = Number.isFinite(bucket.down) ? Math.max(0, bucket.down) : 0;
      point.up += up;
      point.down += down;
      summary.up += up;
      summary.down += down;
      summary.hasRecords = true;
    }
  }
  return summary;
}
