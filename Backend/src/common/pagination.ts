import { z } from 'zod';
import { ApiError } from './errors.js';

export const DEFAULT_PAGE_SIZE = 50;

export function normalizePageLimit(
  rawLimit?: unknown,
  defaultLimit = DEFAULT_PAGE_SIZE,
  maxLimit = 50,
): number {
  if (rawLimit === undefined || rawLimit === null || rawLimit === '') {
    return defaultLimit;
  }
  return z.coerce
    .number()
    .int()
    .min(1)
    .max(maxLimit, `Số mục mỗi trang tối đa là ${maxLimit}.`)
    .parse(rawLimit);
}

export function encodeCompositeCursor(ts: Date | string, id: string): string {
  const iso = ts instanceof Date ? ts.toISOString() : ts.trim();
  return Buffer.from(JSON.stringify([iso, id]), 'utf8').toString('base64url');
}

export function decodeCompositeCursor(raw?: string): { ts: string; id: string } | null {
  if (!raw || !raw.trim()) return null;
  try {
    const parsed = JSON.parse(Buffer.from(raw.trim(), 'base64url').toString('utf8'));
    if (
      !Array.isArray(parsed) ||
      parsed.length !== 2 ||
      typeof parsed[0] !== 'string' ||
      typeof parsed[1] !== 'string'
    ) {
      throw new Error('Invalid cursor shape');
    }
    const rawTs = parsed[0].trim();
    const ts = new Date(rawTs);
    if (Number.isNaN(ts.getTime()) || !parsed[1].trim() || parsed[1].length > 120) {
      throw new Error('Invalid cursor timestamp or id');
    }
    return { ts: rawTs, id: parsed[1] };
  } catch {
    throw new ApiError(422, 'INVALID_CURSOR', 'Con trỏ phân trang không hợp lệ.');
  }
}
