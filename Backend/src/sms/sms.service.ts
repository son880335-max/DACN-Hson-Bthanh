import { createHash, createHmac, randomBytes, randomUUID, scryptSync, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';
import { Actor, normalizePhone, requireAdmin, requireRole } from '../auth/auth.service.js';
import { CatalogsService } from '../common/catalogs.js';
import { AppConfig } from '../common/config.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import { DEFAULT_PAGE_SIZE, normalizePageLimit } from '../common/pagination.js';
import { PushService } from '../common/push.service.js';
import { decryptSecret, encryptSecret, resolveSettingsKeyMaterial } from '../common/secret-box.js';
import { reliefTypes, urgencyLevels } from '../requests/schemas.js';
import { AndroidSmsGatewayClient } from './sms-gateway.client.js';
import { assertPublicDestination, isPrivateOrLocalHostname } from './ssrf-guard.js';

function safeSecretEqual(provided: string | undefined, expected: string): boolean {
  if (!provided || !expected) return false;
  const a = Buffer.from(provided, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

export interface SmsSettings {
  maxPerHour: number;
  maxPerDay: number;
  requirePin: boolean;
  gatewayPhone: string;
  webhookEnabled: boolean;
  otpEnabled: boolean;
  gatewayApiUrl: string;
  gatewayUsername: string;
  hasGatewayPassword: boolean;
  gatewaySimNumber: number | null;
  sendReplies: boolean;
  webhookMode: 'none' | 'simulator' | 'webhook';
  webhookSecretConfigured: boolean;
}

interface StoredSmsSettings {
  maxPerHour?: number;
  maxPerDay?: number;
  requirePin?: boolean;
  gatewayPhone?: string;
  webhookEnabled?: boolean;
  otpEnabled?: boolean;
  gatewayApiUrl?: string;
  gatewayUsername?: string;
  gatewayPasswordEnc?: string;
  gatewayPasswordCleared?: boolean;
  gatewaySimNumber?: number | null;
  sendReplies?: boolean;
}

const DEFAULT_GATEWAY_API_URL = 'https://api.sms-gate.app/3rdparty/v1/messages';

function validateGatewayApiUrl(rawUrl: string, isProd: boolean): string {
  const trimmed = rawUrl.trim();
  if (!trimmed) return DEFAULT_GATEWAY_API_URL;
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Địa chỉ API SMS Gateway chưa đúng định dạng URL.');
  }
  if (parsed.username || parsed.password) {
    throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Không nhúng tài khoản/mật khẩu trực tiếp vào URL Gateway.');
  }
  if (isProd) {
    if (parsed.protocol !== 'https:') {
      throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Môi trường vận hành bắt buộc dùng HTTPS cho URL SMS Gateway.');
    }
    if (isPrivateOrLocalHostname(parsed.hostname)) {
      throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Không được trỏ URL SMS Gateway về địa chỉ mạng nội bộ.');
    }
  } else if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') {
    throw new ApiError(422, 'INVALID_GATEWAY_URL', 'URL SMS Gateway phải dùng giao thức HTTP hoặc HTTPS.');
  }
  return parsed.toString();
}

const smsSettingsSchema = z.object({
  maxPerHour: z.coerce.number().int().min(1).max(60),
  maxPerDay: z.coerce.number().int().min(1).max(500),
  requirePin: z.boolean(),
  gatewayPhone: z.string().trim().max(30).default(''),
  webhookEnabled: z.boolean(),
  otpEnabled: z.boolean().optional(),
  gatewayApiUrl: z.string().trim().max(500).optional(),
  gatewayUsername: z.string().trim().max(120).optional(),
  gatewayPassword: z.string().max(256).optional(),
  clearGatewayPassword: z.boolean().optional(),
  gatewaySimNumber: z.union([z.literal(1), z.literal(2), z.null()]).optional(),
  sendReplies: z.boolean().optional(),
}).strict().refine(v => v.maxPerDay >= v.maxPerHour, 'Giới hạn mỗi ngày phải lớn hơn hoặc bằng giới hạn mỗi giờ.');

function foldAscii(text: string): string {
  return text
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/Đ/g, 'D')
    .toUpperCase();
}

function hashSmsPin(pin: string, salt: string): string {
  return scryptSync(pin, salt, 32).toString('hex');
}

function mapNeeds(rawNeeds: string): (typeof reliefTypes)[number][] {
  const upper = foldAscii(rawNeeds);
  const found: (typeof reliefTypes)[number][] = [];
  const rules: Array<[RegExp, (typeof reliefTypes)[number]]> = [
    [/SO\s*TAN|EVAC/, 'Sơ tán'],
    [/THUC\s*PHAM|LUONG\s*THUC|LUONG\s*KHO|DO\s*AN|SUA/, 'Thực phẩm'],
    [/NUOC\s*UONG|NUOC\s*SACH|\bNUOC\b/, 'Nước uống'],
    [/THUOC\s*MEN|Y\s*TE|\bTHUOC\b/, 'Thuốc men'],
    [/CUU\s*HO|CUU\s*NAN|AO\s*PHAO|XUONG/, 'Cứu hộ'],
  ];
  for (const [pattern, label] of rules) {
    if (pattern.test(upper) && !found.includes(label)) {
      found.push(label);
    }
  }
  return found;
}

export interface ParsedSmsCommand {
  pin?: string;
  urgency: (typeof urgencyLevels)[number];
  people: number;
  types: (typeof reliefTypes)[number][];
  address: string;
}

export function parseSmsSyntax(
  rawBody: string,
  requirePin: boolean
): { ok: true; value: ParsedSmsCommand } | { ok: false; code: string; reason: string } {
  const trimmed = rawBody.trim();
  if (!trimmed) {
    return { ok: false, code: 'INVALID_SMS_SYNTAX', reason: 'Nội dung SMS trống.' };
  }
  const pipeIndex = trimmed.indexOf('|');
  if (pipeIndex < 0) {
    return {
      ok: false,
      code: 'INVALID_SMS_SYNTAX',
      reason: 'Thiếu dấu | ngăn cách phần mã lệnh và địa chỉ/mốc nhận diện.',
    };
  }
  const headerPart = foldAscii(trimmed.slice(0, pipeIndex)).trim();
  const addressPart = trimmed.slice(pipeIndex + 1).trim();
  if (addressPart.length < 5) {
    return {
      ok: false,
      code: 'INVALID_SMS_SYNTAX',
      reason: 'Địa chỉ/mốc nhận diện sau dấu | cần ít nhất 5 ký tự.',
    };
  }

  const tokens = headerPart.split(/\s+/).filter(Boolean);
  const headToken = tokens[0] ?? '';
  if (tokens.length < 4 || !['CUUTRO', 'CT'].includes(headToken)) {
    return {
      ok: false,
      code: 'INVALID_SMS_SYNTAX',
      reason: 'Tin nhắn phải bắt đầu bằng CUUTRO (ví dụ: CUUTRO 1234 KC 4 SO TAN, NUOC UONG | Dia chi).',
    };
  }

  let idx = 1;
  let pin: string | undefined;
  if (/^\d{4,6}$/.test(tokens[idx] ?? '')) {
    pin = tokens[idx];
    idx++;
  } else if (requirePin) {
    return {
      ok: false,
      code: 'MISSING_PIN',
      reason: 'Thiếu mã PIN SMS (4-6 chữ số) ngay sau chữ CUUTRO.',
    };
  }

  const urgencyToken = tokens[idx] ?? '';
  const urgencyMap: Record<string, (typeof urgencyLevels)[number]> = {
    KC: 'Khẩn cấp',
    KHANCAP: 'Khẩn cấp',
    CA: 'Cao',
    HT: 'Cao',
    CAO: 'Cao',
    BT: 'Trung bình',
    TB: 'Trung bình',
  };
  const urgency = urgencyMap[urgencyToken];
  if (!urgency) {
    return {
      ok: false,
      code: 'INVALID_SMS_SYNTAX',
      reason: 'Mã mức độ khẩn cấp phải là KC (Khẩn cấp), CA/HT (Cao) hoặc TB (Trung bình).',
    };
  }
  idx++;

  const people = Number.parseInt(tokens[idx] ?? '', 10);
  if (!Number.isInteger(people) || people < 1 || people > 500) {
    return {
      ok: false,
      code: 'INVALID_SMS_SYNTAX',
      reason: 'Số người cần hỗ trợ phải là số nguyên từ 1 đến 500.',
    };
  }
  idx++;

  const needsText = tokens.slice(idx).join(' ');
  const types = mapNeeds(needsText);
  if (!types.length) {
    return {
      ok: false,
      code: 'INVALID_SMS_SYNTAX',
      reason: 'Không nhận diện được nhu cầu hợp lệ (SO TAN, THUC PHAM, NUOC UONG, THUOC MEN, CUU HO).',
    };
  }

  return {
    ok: true,
    value: {
      pin,
      urgency,
      people,
      types,
      address: addressPart.slice(0, 1000),
    },
  };
}

export const WEBHOOK_TIMESTAMP_TOLERANCE_SECONDS = 300;
const WEBHOOK_REPLAY_TTL_MS = 10 * 60_000;
const MAX_REPLAY_CACHE_ENTRIES = 5000;

export function verifyCapcom6Signature(
  rawBody: string | undefined,
  signature: string | undefined,
  timestamp: string | undefined,
  secret: string,
  nowMs = Date.now(),
): boolean {
  if (!rawBody || !signature || !timestamp || !secret) return false;
  const trimmedTs = timestamp.trim();
  if (!/^\d{9,16}$/.test(trimmedTs)) return false;
  const rawNum = Number(trimmedTs);
  if (!Number.isSafeInteger(rawNum) || rawNum <= 0) return false;
  const tsSec = rawNum >= 1_000_000_000_000 ? Math.floor(rawNum / 1000) : rawNum;
  const nowSec = Math.floor(nowMs / 1000);
  if (Math.abs(nowSec - tsSec) > WEBHOOK_TIMESTAMP_TOLERANCE_SECONDS) {
    return false;
  }
  const expected = createHmac('sha256', secret)
    .update(`${rawBody}${timestamp}`)
    .digest('hex');
  return safeSecretEqual(signature.toLowerCase(), expected.toLowerCase());
}

export interface InboundWebhookAuth {
  secret?: string;
  signature?: string;
  timestamp?: string;
  rawBody?: string;
}

export class SmsService {
  private readonly seenWebhookEvents = new Map<string, number>();

  constructor(
    private readonly db: Database,
    private readonly config: AppConfig,
    private readonly catalogs?: CatalogsService,
    private readonly gatewayClient?: AndroidSmsGatewayClient,
    private readonly push?: PushService
  ) {}

  private assertNotReplayed(replayKey: string, nowMs = Date.now()) {
    if (this.seenWebhookEvents.size >= 500) {
      for (const [key, expiresAt] of this.seenWebhookEvents.entries()) {
        if (expiresAt <= nowMs) this.seenWebhookEvents.delete(key);
      }
    }
    const existing = this.seenWebhookEvents.get(replayKey);
    if (existing !== undefined && existing > nowMs) {
      throw new ApiError(409, 'WEBHOOK_REPLAY_DETECTED', 'Sự kiện webhook SMS đã được xử lý trước đó.');
    }
    if (this.seenWebhookEvents.size >= MAX_REPLAY_CACHE_ENTRIES) {
      const oldestKey = this.seenWebhookEvents.keys().next().value;
      if (oldestKey !== undefined) this.seenWebhookEvents.delete(oldestKey);
    }
    this.seenWebhookEvents.set(replayKey, nowMs + WEBHOOK_REPLAY_TTL_MS);
  }

  private async getActiveCatalog() {
    if (this.catalogs) {
      return this.catalogs.getCatalogs();
    }
    return {
      reliefTypes: [...reliefTypes],
      urgencyLevels: [...urgencyLevels],
    };
  }

  private resolveTypesAgainstCatalog(parsedTypes: string[], rawSmsText: string, catalogTypes: string[]): string[] {
    const byFolded = new Map<string, string>();
    for (const item of catalogTypes) {
      byFolded.set(foldAscii(item), item);
    }
    const resolved: string[] = [];
    for (const t of parsedTypes) {
      const matched = byFolded.get(foldAscii(t));
      if (matched && !resolved.includes(matched)) {
        resolved.push(matched);
      }
    }
    const upperHeader = foldAscii(rawSmsText.split('|')[0] ?? '');
    for (const [folded, canonical] of byFolded.entries()) {
      if (folded.length >= 2 && upperHeader.includes(folded) && !resolved.includes(canonical)) {
        resolved.push(canonical);
      }
    }
    return resolved;
  }

  private resolveUrgencyAgainstCatalog(parsedUrgency: string, catalogUrgencies: string[]): string {
    const exact = catalogUrgencies.find(u => foldAscii(u) === foldAscii(parsedUrgency));
    if (exact) return exact;
    if (parsedUrgency === 'Khẩn cấp') return catalogUrgencies[0] ?? parsedUrgency;
    if (parsedUrgency === 'Cao') return catalogUrgencies[Math.min(1, Math.max(0, catalogUrgencies.length - 1))] ?? parsedUrgency;
    return catalogUrgencies[catalogUrgencies.length - 1] ?? parsedUrgency;
  }

  private async readStoredSettings(): Promise<StoredSmsSettings> {
    const res = await this.db.pool.query(
      "SELECT value FROM system_settings WHERE key='sms_settings'"
    );
    return (res.rows[0]?.value ?? {}) as StoredSmsSettings;
  }

  private resolveRuntimeConfig(stored: StoredSmsSettings) {
    const isProd = this.config.NODE_ENV === 'production';
    const rawUrl = (stored.gatewayApiUrl ?? this.config.SMS_GATEWAY_API_URL) || DEFAULT_GATEWAY_API_URL;
    let gatewayPassword = '';
    if (stored.gatewayPasswordEnc) {
      gatewayPassword = decryptSecret(stored.gatewayPasswordEnc, resolveSettingsKeyMaterial(this.config));
    } else if (!stored.gatewayPasswordCleared) {
      gatewayPassword = this.config.SMS_GATEWAY_PASSWORD || '';
    }
    const gatewayUsername = (stored.gatewayUsername ?? this.config.SMS_GATEWAY_USERNAME ?? '').trim();
    const gatewaySimNumber = stored.gatewaySimNumber !== undefined
      ? stored.gatewaySimNumber
      : (this.config.SMS_GATEWAY_SIM_NUMBER ?? null);

    return {
      maxPerHour: Number(stored.maxPerHour ?? 3),
      maxPerDay: Number(stored.maxPerDay ?? 10),
      requirePin: stored.requirePin ?? false,
      gatewayPhone: (stored.gatewayPhone ?? this.config.SMS_GATEWAY_PHONE ?? '').trim(),
      webhookEnabled: stored.webhookEnabled ?? true,
      otpEnabled: stored.otpEnabled ?? (this.config.OTP_SENDER_MODE === 'sms_gateway'),
      gatewayApiUrl: validateGatewayApiUrl(rawUrl, isProd),
      gatewayUsername,
      gatewayPassword,
      gatewaySimNumber,
      sendReplies: stored.sendReplies ?? this.config.SMS_GATEWAY_SEND_REPLIES,
    };
  }

  private toAdminView(runtime: ReturnType<SmsService['resolveRuntimeConfig']>): SmsSettings {
    return {
      maxPerHour: runtime.maxPerHour,
      maxPerDay: runtime.maxPerDay,
      requirePin: runtime.requirePin,
      gatewayPhone: runtime.gatewayPhone,
      webhookEnabled: runtime.webhookEnabled,
      otpEnabled: runtime.otpEnabled,
      gatewayApiUrl: runtime.gatewayApiUrl,
      gatewayUsername: runtime.gatewayUsername,
      hasGatewayPassword: runtime.gatewayPassword.length > 0,
      gatewaySimNumber: runtime.gatewaySimNumber,
      sendReplies: runtime.sendReplies,
      webhookMode: this.config.SMS_WEBHOOK_MODE,
      webhookSecretConfigured: this.config.SMS_WEBHOOK_SECRET.length > 0,
    };
  }

  async getSettings(): Promise<SmsSettings> {
    const stored = await this.readStoredSettings();
    return this.toAdminView(this.resolveRuntimeConfig(stored));
  }

  async resolveOtpGatewayClient(): Promise<AndroidSmsGatewayClient | null> {
    const stored = await this.readStoredSettings();
    const runtime = this.resolveRuntimeConfig(stored);
    if (!runtime.otpEnabled) return null;
    if (runtime.gatewayApiUrl && runtime.gatewayUsername && runtime.gatewayPassword) {
      return new AndroidSmsGatewayClient({
        apiUrl: runtime.gatewayApiUrl,
        username: runtime.gatewayUsername,
        password: runtime.gatewayPassword,
        simNumber: runtime.gatewaySimNumber ?? undefined,
        enforcePublicHost: this.config.NODE_ENV === 'production',
      });
    }
    return this.gatewayClient ?? null;
  }

  private async resolveReplyGatewayClient(): Promise<AndroidSmsGatewayClient | null> {
    const stored = await this.readStoredSettings();
    const runtime = this.resolveRuntimeConfig(stored);
    if (!runtime.sendReplies) return null;
    if (runtime.gatewayApiUrl && runtime.gatewayUsername && runtime.gatewayPassword) {
      return new AndroidSmsGatewayClient({
        apiUrl: runtime.gatewayApiUrl,
        username: runtime.gatewayUsername,
        password: runtime.gatewayPassword,
        simNumber: runtime.gatewaySimNumber ?? undefined,
        enforcePublicHost: this.config.NODE_ENV === 'production',
      });
    }
    return this.gatewayClient ?? null;
  }

  async adminGetSettings(actor: Actor): Promise<SmsSettings> {
    requireAdmin(actor, 'settings:manage');
    return this.getSettings();
  }

  async adminUpdateSettings(actor: Actor, input: unknown): Promise<SmsSettings> {
    requireAdmin(actor, 'settings:manage');
    const data = smsSettingsSchema.parse(input);
    const prev = await this.readStoredSettings();
    const isProd = this.config.NODE_ENV === 'production';

    const nextStored: StoredSmsSettings = {
      ...prev,
      maxPerHour: data.maxPerHour,
      maxPerDay: data.maxPerDay,
      requirePin: data.requirePin,
      gatewayPhone: data.gatewayPhone,
      webhookEnabled: data.webhookEnabled,
      otpEnabled: data.otpEnabled ?? prev.otpEnabled ?? (this.config.OTP_SENDER_MODE === 'sms_gateway'),
      gatewayApiUrl: data.gatewayApiUrl !== undefined
        ? validateGatewayApiUrl(data.gatewayApiUrl, isProd)
        : (prev.gatewayApiUrl ?? (this.config.SMS_GATEWAY_API_URL || DEFAULT_GATEWAY_API_URL)),
      gatewayUsername: data.gatewayUsername !== undefined
        ? data.gatewayUsername
        : (prev.gatewayUsername ?? this.config.SMS_GATEWAY_USERNAME ?? ''),
      gatewaySimNumber: data.gatewaySimNumber !== undefined
        ? data.gatewaySimNumber
        : (prev.gatewaySimNumber ?? this.config.SMS_GATEWAY_SIM_NUMBER ?? null),
      sendReplies: data.sendReplies ?? prev.sendReplies ?? this.config.SMS_GATEWAY_SEND_REPLIES,
    };

    if (isProd && nextStored.gatewayApiUrl) {
      await assertPublicDestination(nextStored.gatewayApiUrl);
    }

    if (data.clearGatewayPassword) {
      delete nextStored.gatewayPasswordEnc;
      nextStored.gatewayPasswordCleared = true;
    } else if (data.gatewayPassword && data.gatewayPassword.trim().length > 0) {
      nextStored.gatewayPasswordEnc = encryptSecret(
        data.gatewayPassword.trim(),
        resolveSettingsKeyMaterial(this.config),
      );
      nextStored.gatewayPasswordCleared = false;
    }

    await this.db.pool.query(
      `INSERT INTO system_settings(key, value, updated_by, updated_at)
       VALUES('sms_settings', $1::jsonb, $2, clock_timestamp())
       ON CONFLICT (key) DO UPDATE SET value=$1::jsonb, updated_by=$2, updated_at=clock_timestamp()`,
      [JSON.stringify(nextStored), actor.id]
    );
    return this.toAdminView(this.resolveRuntimeConfig(nextStored));
  }

  async sendTestSms(actor: Actor, input: unknown) {
    requireAdmin(actor, 'settings:manage');
    const body = z.object({
      phone: z.string().trim().min(6).max(40),
      message: z.string().trim().min(1).max(300).optional(),
    }).strict().parse(input);
    const phone = normalizePhone(body.phone);
    const stored = await this.readStoredSettings();
    const runtime = this.resolveRuntimeConfig(stored);
    const client = (runtime.gatewayApiUrl && runtime.gatewayUsername && runtime.gatewayPassword)
      ? new AndroidSmsGatewayClient({
          apiUrl: runtime.gatewayApiUrl,
          username: runtime.gatewayUsername,
          password: runtime.gatewayPassword,
          simNumber: runtime.gatewaySimNumber ?? undefined,
          enforcePublicHost: this.config.NODE_ENV === 'production',
        })
      : this.gatewayClient;
    if (!client) {
      throw new ApiError(
        503,
        'SMS_PROVIDER_NOT_CONFIGURED',
        'Chưa cấu hình đủ URL, Username và Password của Cloud Server SMS Gateway.'
      );
    }
    const text = body.message ?? '[CuuTroLuLut] Kiem tra ket noi SMS Gateway va SIM thanh cong.';
    await client.sendSms(phone, text);
    return { sent: true, phone };
  }

  async getClientConfig(actor: Actor) {
    const settings = await this.getSettings();
    const acc = await this.db.pool.query(
      'SELECT sms_pin_hash IS NOT NULL AS has_pin FROM accounts WHERE id=$1',
      [actor.id]
    );
    const gateway = settings.gatewayPhone || this.config.SMS_GATEWAY_PHONE || '';
    return {
      gatewayPhone: gateway,
      gatewayConfigured: gateway.length > 0,
      requirePin: settings.requirePin,
      hasSmsPin: Boolean(acc.rows[0]?.has_pin),
      syntaxExample: settings.requirePin
        ? 'CUUTRO <MA_PIN> <KC|CA|TB> <SO_NGUOI> <SO TAN, NUOC UONG> | <DIA_CHI_VA_MOC>'
        : 'CUUTRO <KC|CA|TB> <SO_NGUOI> <SO TAN, NUOC UONG> | <DIA_CHI_VA_MOC>',
      simulatorEnabled:
        this.config.NODE_ENV !== 'production' &&
        (this.config.SMS_WEBHOOK_MODE === 'simulator' || this.config.SMS_WEBHOOK_MODE === 'none'),
    };
  }

  async setSmsPin(actor: Actor, input: unknown) {
    requireRole(actor, 'citizen');
    const body = z.object({
      pin: z.string().trim().regex(/^\d{4,6}$/, 'Mã PIN SMS phải gồm 4 đến 6 chữ số.'),
    }).strict().parse(input);

    const salt = randomBytes(16).toString('hex');
    const hash = hashSmsPin(body.pin, salt);
    await this.db.pool.query(
      'UPDATE accounts SET sms_pin_salt=$2, sms_pin_hash=$3 WHERE id=$1',
      [actor.id, salt, hash]
    );
    return { updated: true };
  }

  private async logOutbound(phone: string, body: string, requestId: string | null = null) {
    await this.db.pool.query(
      `INSERT INTO sms_messages(id, direction, phone, body, status, request_id)
       VALUES($1, 'outbound', $2, $3, 'sent', $4)`,
      [randomUUID(), phone, body, requestId]
    );
    const client = await this.resolveReplyGatewayClient();
    if (client) {
      client.sendSms(phone, body).catch(err => {
        console.warn('Không gửi được SMS phản hồi qua Android SMS Gateway:', err instanceof Error ? err.message : String(err));
      });
    }
    return body;
  }

  private normalizeInboundPayload(input: unknown): {
    ignored?: boolean;
    from: string;
    text: string;
    latitude?: number;
    longitude?: number;
  } {
    if (input && typeof input === 'object' && 'event' in input && 'payload' in input) {
      const capcom = z.object({
        event: z.string(),
        payload: z.object({
          phoneNumber: z.string().trim().min(6).max(40),
          message: z.string().max(1000),
        }).passthrough(),
      }).passthrough().parse(input);
      if (capcom.event !== 'sms:received') {
        return { ignored: true, from: '', text: '' };
      }
      return {
        from: capcom.payload.phoneNumber,
        text: capcom.payload.message,
      };
    }

    const legacy = z.object({
      from: z.string().trim().min(6).max(40),
      text: z.string().max(1000),
      latitude: z.coerce.number().min(-90).max(90).optional(),
      longitude: z.coerce.number().min(-180).max(180).optional(),
    }).strict().parse(input);
    return legacy;
  }

  async handleInboundWebhook(input: unknown, authOrSecret?: string | InboundWebhookAuth) {
    const auth: InboundWebhookAuth = typeof authOrSecret === 'string'
      ? { secret: authOrSecret }
      : (authOrSecret ?? {});
    const settings = await this.getSettings();
    if (!settings.webhookEnabled) {
      throw new ApiError(503, 'SMS_GATEWAY_DISABLED', 'Cổng tiếp nhận SMS hiện đang tạm tắt bởi quản trị viên.');
    }
    const allowStaticSecret = this.config.NODE_ENV !== 'production' || this.config.SMS_WEBHOOK_ALLOW_STATIC_SECRET;
    const verifiedByHmac = verifyCapcom6Signature(
      auth.rawBody,
      auth.signature,
      auth.timestamp,
      this.config.SMS_WEBHOOK_SECRET,
    );
    const verifiedByStatic = allowStaticSecret && safeSecretEqual(auth.secret, this.config.SMS_WEBHOOK_SECRET);
    const checkAuth = () => verifiedByHmac || verifiedByStatic;

    if (this.config.NODE_ENV === 'production') {
      if (this.config.SMS_WEBHOOK_MODE !== 'webhook') {
        throw new ApiError(503, 'SMS_WEBHOOK_NOT_CONFIGURED', 'Cổng tiếp nhận SMS chưa được cấu hình ở môi trường vận hành.');
      }
      if (!checkAuth()) {
        throw new ApiError(401, 'INVALID_WEBHOOK_SECRET', 'Xác thực webhook SMS không hợp lệ.');
      }
    } else if (this.config.SMS_WEBHOOK_MODE === 'webhook') {
      if (!checkAuth()) {
        throw new ApiError(401, 'INVALID_WEBHOOK_SECRET', 'Xác thực webhook SMS không hợp lệ.');
      }
    }

    const capcomEventId =
      input && typeof input === 'object'
        ? String((input as any).id ?? (input as any).payload?.messageId ?? '').trim()
        : '';
    if (verifiedByHmac || capcomEventId) {
      const replayMaterial = capcomEventId
        ? `event:${capcomEventId}`
        : `hmac:${auth.timestamp ?? ''}:${(auth.signature ?? '').toLowerCase()}`;
      const replayKey = createHash('sha256').update(replayMaterial).digest('hex');
      this.assertNotReplayed(replayKey);
    }

    const body = this.normalizeInboundPayload(input);
    if (body.ignored) {
      return { ignored: true };
    }

    const phone = normalizePhone(body.from);
    const msgId = randomUUID();

    // 1. Kiểm tra giới hạn tần suất SMS theo SĐT (US-075)
    const rate = await this.db.pool.query(
      `SELECT
         COUNT(*) FILTER (WHERE created_at > now() - interval '1 hour')::int AS h,
         COUNT(*) FILTER (WHERE created_at > now() - interval '1 day')::int AS d
       FROM sms_messages
       WHERE phone=$1 AND direction='inbound'`,
      [phone]
    );
    const { h, d } = rate.rows[0] ?? { h: 0, d: 0 };
    if (h >= settings.maxPerHour || d >= settings.maxPerDay) {
      await this.db.pool.query(
        `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason)
         VALUES($1, 'inbound', $2, $3, 'rejected', 'SMS_RATE_LIMITED', 'Vượt giới hạn tần suất gửi SMS')`,
        [msgId, phone, body.text]
      );
      const reply = await this.logOutbound(
        phone,
        'CUUTRO: So dien thoai cua ban da vuot gioi han gui SMS trong gio/ngay. Vui long thu lai sau hoac dung ung dung.'
      );
      return { id: msgId, status: 'rejected', errorCode: 'SMS_RATE_LIMITED', reply };
    }

    // 2. Xác thực tài khoản & mã PIN SMS (US-074)
    const accRes = await this.db.pool.query(
      `SELECT id, role, phone_verified_at, locked_at, sms_pin_salt, sms_pin_hash
       FROM accounts WHERE phone=$1`,
      [phone]
    );
    const account = accRes.rows[0];
    if (!account || account.role !== 'citizen' || !account.phone_verified_at || account.locked_at) {
      await this.db.pool.query(
        `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason)
         VALUES($1, 'inbound', $2, $3, 'pending_review', 'PHONE_NOT_VERIFIED', 'Số điện thoại chưa đăng ký hoặc chưa xác thực/bị khóa')`,
        [msgId, phone, body.text]
      );
      const reply = await this.logOutbound(
        phone,
        'CUUTRO: So dien thoai chua xac thuc trong he thong. Tin nhan da duoc chuyen cho quan tri vien kiem tra.'
      );
      return { id: msgId, status: 'pending_review', errorCode: 'PHONE_NOT_VERIFIED', reply };
    }

    // 3. Phân tích cú pháp tin nhắn
    const parsed = parseSmsSyntax(body.text, settings.requirePin);
    if (!parsed.ok) {
      await this.db.pool.query(
        `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason)
         VALUES($1, 'inbound', $2, $3, 'pending_review', $4, $5)`,
        [msgId, phone, body.text, parsed.code, parsed.reason]
      );
      const syntaxGuide = settings.requirePin
        ? 'CUUTRO: Sai cu phap. Mau: CUUTRO <PIN> <KC|CA|TB> <SO_NGUOI> <SO TAN, NUOC UONG> | <Dia chi>'
        : 'CUUTRO: Sai cu phap. Mau: CUUTRO <KC|CA|TB> <SO_NGUOI> <SO TAN, NUOC UONG> | <Dia chi>';
      const reply = await this.logOutbound(phone, syntaxGuide);
      return { id: msgId, status: 'pending_review', errorCode: parsed.code, reason: parsed.reason, reply };
    }

    if (settings.requirePin) {
      const providedPin = parsed.value.pin ?? '';
      let pinValid = false;
      if (account.sms_pin_salt && account.sms_pin_hash && providedPin.length >= 4) {
        const computed = hashSmsPin(providedPin, account.sms_pin_salt);
        pinValid = timingSafeEqual(
          Buffer.from(computed, 'hex'),
          Buffer.from(account.sms_pin_hash, 'hex')
        );
      }
      if (!pinValid) {
        await this.db.pool.query(
          `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason, parsed_payload)
           VALUES($1, 'inbound', $2, $3, 'pending_review', 'INVALID_SMS_PIN', 'Mã PIN SMS không đúng hoặc chưa được thiết lập', $4::jsonb)`,
          [msgId, phone, body.text, JSON.stringify({ ...parsed.value, pin: undefined })]
        );
        const reply = await this.logOutbound(
          phone,
          'CUUTRO: Ma PIN SMS chua dung hoac chua thiet lap trong ung dung. Tin nhan da chuyen cho quan tri vien ho tro.'
        );
        return { id: msgId, status: 'pending_review', errorCode: 'INVALID_SMS_PIN', reply };
      }
    }

    // 4. Đối chiếu danh mục động & tạo yêu cầu cứu trợ từ SMS
    const activeCatalog = await this.getActiveCatalog();
    const resolvedTypes = this.resolveTypesAgainstCatalog(parsed.value.types, body.text, activeCatalog.reliefTypes);
    if (!resolvedTypes.length) {
      await this.db.pool.query(
        `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason, parsed_payload)
         VALUES($1, 'inbound', $2, $3, 'pending_review', 'INVALID_CATALOG_TYPE', 'Nhu cầu cứu trợ trong SMS không còn trong danh mục đang áp dụng', $4::jsonb)`,
        [msgId, phone, body.text, JSON.stringify({ ...parsed.value, pin: undefined })]
      );
      const reply = await this.logOutbound(
        phone,
        'CUUTRO: Nhu cau trong SMS chua khop danh muc hien hanh. Tin nhan da duoc chuyen toi quan tri vien.'
      );
      return { id: msgId, status: 'pending_review', errorCode: 'INVALID_CATALOG_TYPE', reply };
    }
    const resolvedUrgency = this.resolveUrgencyAgainstCatalog(parsed.value.urgency, activeCatalog.urgencyLevels);
    const isEmergency = parsed.value.urgency === 'Khẩn cấp' || resolvedUrgency === 'Khẩn cấp';
    const legalBasis = isEmergency ? 'vital_interest' : 'consent';

    const reqId = randomUUID();
    const nowIso = new Date().toISOString();
    const lat = body.latitude ?? 16.0;
    const lon = body.longitude ?? 107.5;
    const requestData = {
      types: resolvedTypes,
      people: parsed.value.people,
      elderly: 0,
      children: 0,
      disabled: 0,
      special: 0,
      specialNotes: 'Yêu cầu gửi qua SMS dự phòng',
      description: `Yêu cầu cứu trợ qua SMS: ${parsed.value.address}`,
      urgency: resolvedUrgency,
      address: parsed.value.address,
      landmark: 'Gửi qua SMS dự phòng (vị trí bản đồ ước lượng, cần xác minh lại)',
      latitude: lat,
      longitude: lon,
      locationSource: 'pin',
      locationConfirmedAt: nowIso,
      clientActionAt: nowIso,
      evidenceIds: [],
      isEmergency,
      legalBasis,
      smsFallback: true,
    };

    try {
      await this.db.transaction(async sql => {
        await sql.query(
          `INSERT INTO relief_requests(id, owner_id, data, latitude, longitude, client_action_at, is_emergency, legal_basis)
           VALUES($1, $2, $3::jsonb, $4, $5, $6, $7, $8)`,
          [reqId, account.id, JSON.stringify(requestData), lat, lon, nowIso, isEmergency, legalBasis]
        );
        await sql.query(
          `INSERT INTO request_history(request_id, actor_id, action, revision, details)
           VALUES($1, $2, 'submitted_via_sms', 1, $3::jsonb)`,
          [reqId, account.id, JSON.stringify({ smsMessageId: msgId })]
        );
        await sql.query(
          `INSERT INTO notices(account_id, request_id, kind, message)
           VALUES($1, $2, 'sms_received', $3)`,
          [account.id, reqId, 'Yêu cầu cứu trợ gửi qua SMS của bạn đã được hệ thống tiếp nhận.']
        );
        await sql.query(
          `INSERT INTO sms_messages(id, direction, phone, body, status, parsed_payload, request_id)
           VALUES($1, 'inbound', $2, $3, 'processed', $4::jsonb, $5)`,
          [msgId, phone, body.text, JSON.stringify({ ...parsed.value, pin: undefined }), reqId]
        );
      });
    } catch (error: any) {
      if (error?.code === '23505' && error?.constraint === 'one_open_request_per_owner') {
        await this.db.pool.query(
          `INSERT INTO sms_messages(id, direction, phone, body, status, error_code, error_reason, parsed_payload)
           VALUES($1, 'inbound', $2, $3, 'pending_review', 'OPEN_REQUEST_EXISTS', 'Tài khoản đang có yêu cầu mở', $4::jsonb)`,
          [msgId, phone, body.text, JSON.stringify({ ...parsed.value, pin: undefined })]
        );
        const reply = await this.logOutbound(
          phone,
          'CUUTRO: Ban dang co yeu cau dang cho xu ly. Tin nhan bo sung da duoc chuyen toi quan tri vien.'
        );
        return { id: msgId, status: 'pending_review', errorCode: 'OPEN_REQUEST_EXISTS', reply };
      }
      throw error;
    }

    const shortId = reqId.slice(0, 8).toUpperCase();
    const reply = await this.logOutbound(
      phone,
      `CUUTRO: Da tiep nhan yeu cau #${shortId} (${parsed.value.people} nguoi, ${parsed.value.urgency}). Vui long giu lien lac.`,
      reqId
    );
    void this.push?.notifyAccount(account.id, {
      title: 'Đã tiếp nhận yêu cầu qua SMS',
      body: `Yêu cầu cứu trợ #${shortId} gửi qua SMS của bạn đã được hệ thống tiếp nhận.`,
      kind: 'sms_received',
      category: 'requestUpdates',
      requestId: reqId,
    });
    return { id: msgId, status: 'processed', requestId: reqId, reply };
  }

  async listQueue(actor: Actor, status?: string, before?: string, limit?: unknown) {
    requireAdmin(actor, 'requests:read');
    const parsedStatus = status ? z.enum(['pending_review', 'processed', 'rejected', 'received', 'all']).parse(status) : 'pending_review';
    const filter = parsedStatus === 'all' ? null : parsedStatus;
    const cursor = before?.trim() ? z.string().uuid().parse(before.trim()) : null;
    const pageSize = normalizePageLimit(limit, DEFAULT_PAGE_SIZE, 50);

    const [countRes, res] = await Promise.all([
      cursor === null
        ? this.db.pool.query(
            `SELECT COUNT(*)::int AS total FROM sms_messages WHERE direction='inbound' AND ($1::text IS NULL OR status=$1)`,
            [filter]
          )
        : Promise.resolve(null),
      this.db.pool.query(
        `SELECT id, phone, body, status, error_code, error_reason, parsed_payload, request_id,
                resolved_by, resolved_at, resolution_note, created_at
         FROM sms_messages
         WHERE direction='inbound' AND ($1::text IS NULL OR status=$1)
           AND ($2::uuid IS NULL OR (created_at, id) < (SELECT created_at, id FROM sms_messages WHERE id=$2))
         ORDER BY created_at DESC, id DESC
         LIMIT $3`,
        [filter, cursor, pageSize + 1]
      ),
    ]);

    const rows = res.rows.slice(0, pageSize);
    return {
      items: rows.map(r => ({
        id: r.id,
        phone: r.phone,
        body: r.body,
        status: r.status,
        errorCode: r.error_code,
        errorReason: r.error_reason,
        parsedPayload: r.parsed_payload,
        requestId: r.request_id,
        resolutionNote: r.resolution_note,
        resolvedAt: r.resolved_at ? new Date(r.resolved_at).toISOString() : null,
        createdAt: new Date(r.created_at).toISOString(),
      })),
      nextCursor: res.rows.length > pageSize ? String(rows.at(-1).id) : null,
      ...(countRes ? { total: Number(countRes.rows[0]?.total ?? rows.length) } : {}),
    };
  }

  async resolveQueueItem(actor: Actor, id: string, input: unknown) {
    requireAdmin(actor, 'requests:review');
    z.string().uuid().parse(id);
    const body = z.object({
      decision: z.enum(['reject', 'mark_resolved', 'create_request']),
      note: z.string().trim().max(1000).default(''),
      address: z.string().trim().min(5).max(1000).optional(),
      people: z.coerce.number().int().min(1).max(500).optional(),
      urgency: z.string().trim().min(1).max(40).optional(),
      types: z.array(z.string().trim().min(1).max(60)).min(1).max(20).optional(),
      latitude: z.coerce.number().min(-90).max(90).optional(),
      longitude: z.coerce.number().min(-180).max(180).optional(),
    }).strict().parse(input);

    const existingRes = await this.db.pool.query(
      "SELECT * FROM sms_messages WHERE id=$1 AND direction='inbound'",
      [id]
    );
    const msg = existingRes.rows[0];
    if (!msg) throw new ApiError(404, 'SMS_NOT_FOUND', 'Không tìm thấy bản ghi SMS trong hàng chờ.');

    if (body.decision === 'reject') {
      await this.db.pool.query(
        `UPDATE sms_messages SET status='rejected', resolved_by=$2, resolved_at=clock_timestamp(), resolution_note=$3 WHERE id=$1`,
        [id, actor.id, body.note || 'Quản trị viên từ chối SMS']
      );
      return { id, status: 'rejected' };
    }

    if (body.decision === 'mark_resolved') {
      await this.db.pool.query(
        `UPDATE sms_messages SET status='processed', resolved_by=$2, resolved_at=clock_timestamp(), resolution_note=$3 WHERE id=$1`,
        [id, actor.id, body.note || 'Đã xử lý kỹ thuật']
      );
      return { id, status: 'processed' };
    }

    // decision === 'create_request'
    const accRes = await this.db.pool.query("SELECT id FROM accounts WHERE phone=$1 AND role='citizen'", [msg.phone]);
    const owner = accRes.rows[0];
    if (!owner) {
      throw new ApiError(422, 'OWNER_NOT_FOUND', 'Không tìm thấy tài khoản người dân ứng với số điện thoại này để tạo yêu cầu.');
    }
    const parsed = msg.parsed_payload ?? {};
    const activeCatalog = await this.getActiveCatalog();
    const address = body.address ?? parsed.address;
    const people = body.people ?? parsed.people ?? 1;
    const rawTypes: string[] = body.types ?? parsed.types ?? [activeCatalog.reliefTypes[0] ?? 'Cứu hộ'];
    const rawUrgency: string = body.urgency ?? parsed.urgency ?? (activeCatalog.urgencyLevels[0] ?? 'Khẩn cấp');
    if (!address) {
      throw new ApiError(422, 'ADDRESS_REQUIRED', 'Cần nhập địa chỉ để tạo yêu cầu từ tin nhắn SMS.');
    }
    const invalidType = rawTypes.find(t => !activeCatalog.reliefTypes.includes(t));
    if (invalidType) {
      throw new ApiError(422, 'INVALID_CATALOG_VALUE', `Loại hỗ trợ "${invalidType}" không nằm trong danh mục đang áp dụng.`);
    }
    if (!activeCatalog.urgencyLevels.includes(rawUrgency)) {
      throw new ApiError(422, 'INVALID_CATALOG_VALUE', `Mức độ khẩn cấp "${rawUrgency}" không nằm trong danh mục đang áp dụng.`);
    }
    const types = rawTypes;
    const urgency = rawUrgency;
    const isEmergency = urgency === 'Khẩn cấp';
    const legalBasis = isEmergency ? 'vital_interest' : 'consent';

    const reqId = randomUUID();
    const nowIso = new Date().toISOString();
    const lat = body.latitude ?? 16.0;
    const lon = body.longitude ?? 107.5;
    const reqData = {
      types,
      people,
      elderly: 0,
      children: 0,
      disabled: 0,
      special: 0,
      specialNotes: 'Tạo từ hàng chờ kỹ thuật SMS',
      description: `Yêu cầu tạo từ SMS (${msg.phone}): ${address}`,
      urgency,
      address,
      landmark: 'Xử lý từ hàng chờ kỹ thuật SMS',
      latitude: lat,
      longitude: lon,
      locationSource: 'pin',
      locationConfirmedAt: nowIso,
      clientActionAt: nowIso,
      evidenceIds: [],
      isEmergency,
      legalBasis,
      smsFallback: true,
    };

    try {
      await this.db.transaction(async sql => {
        await sql.query(
          `INSERT INTO relief_requests(id, owner_id, data, latitude, longitude, client_action_at, is_emergency, legal_basis)
           VALUES($1, $2, $3::jsonb, $4, $5, $6, $7, $8)`,
          [reqId, owner.id, JSON.stringify(reqData), lat, lon, nowIso, isEmergency, legalBasis]
        );
        await sql.query(
          `INSERT INTO request_history(request_id, actor_id, action, revision, details)
           VALUES($1, $2, 'created_from_sms_queue', 1, $3::jsonb)`,
          [reqId, actor.id, JSON.stringify({ smsMessageId: id, note: body.note })]
        );
        await sql.query(
          `INSERT INTO notices(account_id, request_id, kind, message)
           VALUES($1, $2, 'sms_received', $3)`,
          [owner.id, reqId, 'Tin nhắn SMS của bạn đã được quản trị viên xử lý và tạo yêu cầu cứu trợ.']
        );
        await sql.query(
          `UPDATE sms_messages SET status='processed', request_id=$2, resolved_by=$3, resolved_at=clock_timestamp(), resolution_note=$4 WHERE id=$1`,
          [id, reqId, actor.id, body.note || 'Đã tạo yêu cầu cứu trợ từ hàng chờ']
        );
      });
    } catch (error: any) {
      if (error?.code === '23505' && error?.constraint === 'one_open_request_per_owner') {
        throw new ApiError(409, 'OPEN_REQUEST_EXISTS', 'Tài khoản này đang có một yêu cầu mở nên không thể tạo yêu cầu mới.');
      }
      throw error;
    }

    await this.logOutbound(
      msg.phone,
      `CUUTRO: Quan tri vien da xu ly tin nhan SMS va tao yeu cau #${reqId.slice(0, 8).toUpperCase()}.`,
      reqId
    );
    return { id, status: 'processed', requestId: reqId };
  }
}
