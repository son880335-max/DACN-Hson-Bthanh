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

export const FCM_MULTICAST_BATCH_SIZE = 500;
const ACCOUNT_QUERY_CHUNK_SIZE = 2000;

export interface PushMessagingClient {
  sendEachForMulticast(message: {
    tokens: string[];
    notification: { title: string; body: string };
    data: Record<string, string>;
    android: { priority: 'high'; notification: { channelId: string; sound: string } };
  }): Promise<{ responses: Array<{ success: boolean; error?: { code?: string } }> }>;
}

export class PushService {
  private firebaseApp: FirebaseApp | null = null;
  private readonly messagingOverride: PushMessagingClient | null;
  private readonly enabled: boolean;

  constructor(private readonly db: Database, config: AppConfig, messagingOverride?: PushMessagingClient) {
    this.messagingOverride = messagingOverride ?? null;
    this.firebaseApp = this.messagingOverride ? null : this.initFirebase(config);
    this.enabled = this.messagingOverride !== null || this.firebaseApp !== null;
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

  private getMessagingClient(): PushMessagingClient | null {
    if (this.messagingOverride) return this.messagingOverride;
    if (!this.firebaseApp) return null;
    return getMessaging(this.firebaseApp) as unknown as PushMessagingClient;
  }

  async notifyAccount(accountId: string, payload: PushPayload): Promise<void> {
    await this.notifyAccounts([accountId], payload);
  }

  async notifyAccounts(accountIds: string[], payload: PushPayload): Promise<void> {
    const messaging = this.getMessagingClient();
    if (!messaging || !accountIds.length) return;
    const uniqueIds = [...new Set(accountIds)];
    const category = payload.category ?? this.classifyCategory(payload.kind, payload.body);

    try {
      const tokenSet = new Set<string>();
      for (let i = 0; i < uniqueIds.length; i += ACCOUNT_QUERY_CHUNK_SIZE) {
        const chunk = uniqueIds.slice(i, i + ACCOUNT_QUERY_CHUNK_SIZE);
        const res = await this.db.pool.query(
          `SELECT t.token, a.notification_preferences
           FROM device_push_tokens t
           JOIN accounts a ON a.id = t.account_id
           WHERE t.account_id = ANY($1::uuid[])
             AND a.locked_at IS NULL
             AND a.deleted_at IS NULL`,
          [chunk],
        );
        for (const row of res.rows) {
          const rawPrefs = row.notification_preferences ?? {};
          const allowed = rawPrefs[category] ?? DEFAULT_NOTIFICATION_PREFERENCES[category];
          if (allowed === false) continue;
          const token = String(row.token ?? '').trim();
          if (token) tokenSet.add(token);
        }
      }

      const tokens = [...tokenSet];
      if (!tokens.length) return;

      const deadTokens: string[] = [];
      for (let i = 0; i < tokens.length; i += FCM_MULTICAST_BATCH_SIZE) {
        const batch = tokens.slice(i, i + FCM_MULTICAST_BATCH_SIZE);
        const result = await messaging.sendEachForMulticast({
          tokens: batch,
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

        result.responses.forEach((resp, idx) => {
          const token = batch[idx];
          if (token && !resp.success && resp.error?.code && INVALID_TOKEN_CODES.has(resp.error.code)) {
            deadTokens.push(token);
          }
        });
      }

      if (deadTokens.length) {
        await this.db.pool.query(
          'DELETE FROM device_push_tokens WHERE token = ANY($1::text[])',
          [[...new Set(deadTokens)]],
        );
      }
    } catch (error) {
      console.warn('Lỗi gửi FCM tới tài khoản:', error instanceof Error ? error.message : String(error));
    }
  }
}
