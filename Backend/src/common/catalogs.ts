import { z } from 'zod';
import { Actor, requireAdmin } from '../auth/auth.service.js';
import { reliefTypes as defaultReliefTypes, urgencyLevels as defaultUrgencyLevels } from '../requests/schemas.js';
import { Database } from './database.js';
import { ApiError } from './errors.js';

export interface CatalogConfig {
  reliefTypes: string[];
  urgencyLevels: string[];
  updatedAt?: string;
}

const DEFAULT_CATALOGS: CatalogConfig = {
  reliefTypes: [...defaultReliefTypes],
  urgencyLevels: [...defaultUrgencyLevels],
};

function cleanUniqueList(items: string[], label: string): string[] {
  const seen = new Set<string>();
  const result: string[] = [];
  for (const raw of items) {
    const trimmed = raw.trim();
    if (!trimmed) continue;
    const key = trimmed.toLocaleLowerCase('vi');
    if (seen.has(key)) {
      throw new ApiError(422, 'DUPLICATE_CATALOG_ITEM', `${label} bị trùng giá trị "${trimmed}".`);
    }
    seen.add(key);
    result.push(trimmed);
  }
  return result;
}

const updateCatalogSchema = z.object({
  reliefTypes: z.array(z.string().trim().min(2, 'Tên loại cứu trợ tối thiểu 2 ký tự.').max(40, 'Tên loại cứu trợ tối đa 40 ký tự.')).min(1).max(20),
  urgencyLevels: z.array(z.string().trim().min(2, 'Tên mức độ khẩn cấp tối thiểu 2 ký tự.').max(30, 'Tên mức độ khẩn cấp tối đa 30 ký tự.')).min(1).max(10),
}).strict();

export class CatalogsService {
  private cached: { value: CatalogConfig; expiresAt: number } | null = null;

  constructor(private readonly db: Database) {}

  invalidateCache() {
    this.cached = null;
  }

  async getCatalogs(): Promise<CatalogConfig> {
    const now = Date.now();
    if (this.cached && this.cached.expiresAt > now) {
      return this.cached.value;
    }
    const res = await this.db.pool.query(
      "SELECT value, updated_at FROM system_settings WHERE key = 'catalogs'"
    );
    const row = res.rows[0];
    const raw = row?.value;
    const reliefTypes = Array.isArray(raw?.reliefTypes) && raw.reliefTypes.length
      ? raw.reliefTypes.map(String)
      : [...DEFAULT_CATALOGS.reliefTypes];
    const urgencyLevels = Array.isArray(raw?.urgencyLevels) && raw.urgencyLevels.length
      ? raw.urgencyLevels.map(String)
      : [...DEFAULT_CATALOGS.urgencyLevels];
    const value: CatalogConfig = {
      reliefTypes,
      urgencyLevels,
      ...(row?.updated_at ? { updatedAt: new Date(row.updated_at).toISOString() } : {}),
    };
    this.cached = { value, expiresAt: now + 5_000 };
    return value;
  }

  async updateCatalogs(actor: Actor, input: unknown): Promise<CatalogConfig> {
    requireAdmin(actor, 'requests:read');
    requireAdmin(actor, 'settings:manage');
    const parsed = updateCatalogSchema.parse(input);
    const reliefTypes = cleanUniqueList(parsed.reliefTypes, 'Loại cứu trợ');
    const urgencyLevels = cleanUniqueList(parsed.urgencyLevels, 'Mức độ khẩn cấp');
    const payload = { reliefTypes, urgencyLevels };

    const updated = await this.db.transaction(async sql => {
      const res = await sql.query(
        `INSERT INTO system_settings(key, value, updated_by, updated_at)
         VALUES ('catalogs', $1::jsonb, $2, clock_timestamp())
         ON CONFLICT (key) DO UPDATE
           SET value = EXCLUDED.value, updated_by = EXCLUDED.updated_by, updated_at = clock_timestamp()
         RETURNING value, updated_at`,
        [JSON.stringify(payload), actor.id]
      );
      await sql.query(
        `INSERT INTO admin_audit(actor_id, target_account_id, action, reason)
         VALUES ($1, $1, 'catalogs.updated', $2)`,
        [actor.id, `Loại: ${reliefTypes.join(', ')} | Mức độ: ${urgencyLevels.join(', ')}`]
      );
      return res.rows[0];
    });

    const result: CatalogConfig = {
      reliefTypes: updated.value.reliefTypes,
      urgencyLevels: updated.value.urgencyLevels,
      updatedAt: new Date(updated.updated_at).toISOString(),
    };
    this.cached = { value: result, expiresAt: Date.now() + 5_000 };
    return result;
  }
}

