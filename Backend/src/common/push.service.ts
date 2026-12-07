import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { cert, getApps, initializeApp, App as FirebaseApp } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { z } from 'zod';
import { Actor, DEFAULT_NOTIFICATION_PREFERENCES } from '../auth/auth.service.js';
import { AppConfig } from './config.js';
import { Database } from './database.js';

export type NotificationCategory = keyof typeof DEFAULT_NOTIFICATION_PREFERENCES;

export interface PushPayload {
  title: string;
  body: string;
  kind: string;
  category?: NotificationCategory;
  requestId?: string | null;
}

const registerTokenSchema = z.object({
  token: z.string().trim().min(20).max(4096),
  platform: z.enum(['android', 'ios', 'web']).default('android'),
}).strict();

const unregisterTokenSchema = z.object({
  token: z.string().trim().min(20).max(4096),
}).strict();

const INVALID_TOKEN_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);

export class PushService {
  private firebaseApp: FirebaseApp | null = null;
  private readonly enabled: boolean;

  constructor(private readonly db: Database, config: AppConfig) {
    this.firebaseApp = this.initFirebase(config);
    this.enabled = this.firebaseApp !== null;
  }

  private initFirebase(config: AppConfig): FirebaseApp | null {
    const rawJson = config.FIREBASE_SERVICE_ACCOUNT_JSON?.trim() || '';
    const filePath = config.FIREBASE_SERVICE_ACCOUNT_PATH?.trim() || '';
    if (!rawJson && !filePath) {
      return null;
    }
    try {
      const parsed = rawJson
        ? JSON.parse(rawJson)
        : JSON.parse(readFileSync(filePath, 'utf8'));
      const appName = `dacn-fcm-${parsed.project_id ?? 'default'}`;
      const existing = getApps().find(a => a.name === appName);
      if (existing) return existing;
      return initializeApp({ credential: cert(parsed) }, appName);
    } catch (error) {
      console.warn('Không khởi tạo được Firebase Admin SDK (FCM sẽ tạm tắt):', error instanceof Error ? error.message : String(error));
      return null;
    }
  }

  public isEnabled(): boolean {
    return this.enabled;
  }

  async registerToken(actor: Actor, input: unknown) {
    const data = registerTokenSchema.parse(input);
    await this.db.pool.query(
      `INSERT INTO device_push_tokens(id, account_id, token, platform, updated_at)
       VALUES($1, $2, $3, $4, clock_timestamp())
       ON CONFLICT (account_id, token)
       DO UPDATE SET platform=EXCLUDED.platform, updated_at=clock_timestamp()`,
      [randomUUID(), actor.id, data.token, data.platform]
    );
    return { registered: true };
  }

  async unregisterToken(actor: Actor, input: unknown) {
    const data = unregisterTokenSchema.parse(input);
    await this.db.pool.query(
      'DELETE FROM device_push_tokens WHERE account_id=$1 AND token=$2',
      [actor.id, data.token]
    );
    return { unregistered: true };
  }

  private classifyCategory(kind: string, body: string): NotificationCategory {
    if (kind === 'needs_info' || kind === 'verification_needed') return 'needsInfoAlerts';
    if (kind.startsWith('task.') || kind.startsWith('dispatch.')) return 'taskChanges';
    if (kind === 'flood_alert' || kind === 'hazard_alert' || /ngập|lũ|tắc đường/i.test(body)) return 'floodAlerts';
    return 'requestUpdates';
  }

  async notifyAccount(accountId: string, payload: PushPayload): Promise<void> {
    if (!this.firebaseApp) return;
    try {
      const prefRes = await this.db.pool.query(
        'SELECT notification_preferences FROM accounts WHERE id=$1 AND locked_at IS NULL AND deleted_at IS NULL',
        [accountId]
      );
      if (!prefRes.rowCount) return;
      const rawPrefs = prefRes.rows[0]?.notification_preferences ?? {};
      const category = payload.category ?? this.classifyCategory(payload.kind, payload.body);
      const allowed = rawPrefs[category] ?? DEFAULT_NOTIFICATION_PREFERENCES[category];
      if (allowed === false) return;

      const tokenRes = await this.db.pool.query(
        'SELECT token FROM device_push_tokens WHERE account_id=$1',
        [accountId]
      );
      const tokens = tokenRes.rows.map(r => String(r.token)).filter(Boolean);
      if (!tokens.length) return;

      const messaging = getMessaging(this.firebaseApp);
      const result = await messaging.sendEachForMulticast({
        tokens,
        notification: {
          title: payload.title,
          body: payload.body,
        },
        data: {
          kind: payload.kind,
          requestId: payload.requestId ?? '',
        },
        android: {
          priority: 'high',
          notification: {
            channelId: 'flood_relief_alerts',
            sound: 'default',
          },
        },
      });

      const deadTokens: string[] = [];
      result.responses.forEach((resp, idx) => {
        const token = tokens[idx];
        if (token && !resp.success && resp.error?.code && INVALID_TOKEN_CODES.has(resp.error.code)) {
          deadTokens.push(token);
        }
      });
      if (deadTokens.length) {
        await this.db.pool.query(
          'DELETE FROM device_push_tokens WHERE account_id=$1 AND token=ANY($2::text[])',
          [accountId, deadTokens]
        );
      }
    } catch (error) {
      console.warn('Lỗi gửi FCM tới tài khoản:', error instanceof Error ? error.message : String(error));
    }
  }

  async notifyAccounts(accountIds: string[], payload: PushPayload): Promise<void> {
    if (!this.firebaseApp || !accountIds.length) return;
    const unique = [...new Set(accountIds)];
    await Promise.allSettled(unique.map(id => this.notifyAccount(id, payload)));
  }
}
