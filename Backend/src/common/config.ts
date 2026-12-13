import { resolve } from 'node:path';
import { z } from 'zod';

const booleanFlag = (defaultVal = false) => z.preprocess(v => {
  if (typeof v === 'boolean') return v;
  if (typeof v === 'string') return ['true', '1', 'yes'].includes(v.toLowerCase().trim());
  return false;
}, z.boolean()).default(defaultVal);

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  DATABASE_URL: z.string().url(),
  HOST: z.string().default('127.0.0.1'),
  PORT: z.coerce.number().int().min(1).max(65535).default(3000),
  CORS_ORIGINS: z.string().default(''),
  MEDIA_DIRECTORY: z.string().default('.local/media'),
  SESSION_HOURS: z.coerce.number().int().min(1).max(720).default(12),
  ADMIN_SESSION_HOURS: z.coerce.number().int().min(1).max(24).default(4),
  ADMIN_IDLE_TIMEOUT_MINUTES: z.coerce.number().int().min(5).max(240).default(60),
  MAX_IMAGE_BYTES: z.coerce.number().int().positive().default(8 * 1024 * 1024),
  MAX_IMAGE_PIXELS: z.coerce.number().int().positive().default(20_000_000),
  MAX_EVIDENCE_LINKS: z.coerce.number().int().min(1).max(100).default(20),
  LOGIN_ATTEMPTS_PER_MINUTE: z.coerce.number().int().positive().default(10),
  OPERATION_RETENTION_DAYS: z.coerce.number().int().positive().default(30),
  MAINTENANCE_INTERVAL_HOURS: z.coerce.number().int().min(0).max(168).default(6),
  JWT_SECRET: z.string().default(''),
  SETTINGS_ENCRYPTION_KEY: z.string().default(''),
  DB_ALLOW_INSECURE: booleanFlag(false),
  TRUST_PROXY: booleanFlag(false),
  DEMO_AUTO_VERIFY: booleanFlag(false),
  OTP_SENDER_MODE: z.enum(['none', 'console', 'sms_gateway']).default('none'),
  SMS_GATEWAY_API_URL: z.string().trim().default('https://api.sms-gate.app/3rdparty/v1/messages'),
  SMS_GATEWAY_USERNAME: z.string().trim().default(''),
  SMS_GATEWAY_PASSWORD: z.string().default(''),
  SMS_GATEWAY_SIM_NUMBER: z.preprocess(
    v => (v === '' || v === undefined || v === null ? undefined : v),
    z.coerce.number().int().min(1).max(2).optional()
  ),
  SMS_GATEWAY_SEND_REPLIES: booleanFlag(false),
  FIREBASE_SERVICE_ACCOUNT_PATH: z.string().trim().default(''),
  FIREBASE_SERVICE_ACCOUNT_JSON: z.string().trim().default(''),
  MAP_PACK_BASE_URL: z.string().trim().default(''),
  SMS_WEBHOOK_MODE: z.enum(['none', 'simulator', 'webhook']).default('none'),
  SMS_WEBHOOK_SECRET: z.string().default(''),
  SMS_WEBHOOK_ALLOW_STATIC_SECRET: booleanFlag(false),
  SMS_GATEWAY_PHONE: z.string().trim().default(''),
});

export function loadConfig(env: NodeJS.ProcessEnv = process.env) {
  const value = envSchema.parse(env);
  if (value.NODE_ENV === 'production') {
    if (value.DEMO_AUTO_VERIFY) {
      throw new Error('DEMO_AUTO_VERIFY is not allowed in production');
    }
    if (value.OTP_SENDER_MODE === 'console') {
      throw new Error('OTP_SENDER_MODE=console is not allowed in production');
    }
    if (value.OTP_SENDER_MODE === 'sms_gateway') {
      if (!value.SMS_GATEWAY_API_URL || !value.SMS_GATEWAY_USERNAME || !value.SMS_GATEWAY_PASSWORD) {
        throw new Error('SMS_GATEWAY_API_URL, SMS_GATEWAY_USERNAME and SMS_GATEWAY_PASSWORD are required when OTP_SENDER_MODE=sms_gateway');
      }
      if (!value.SMS_GATEWAY_API_URL.startsWith('https://')) {
        throw new Error('SMS_GATEWAY_API_URL must use HTTPS in production');
      }
    }
    if (value.SMS_WEBHOOK_MODE === 'simulator') {
      throw new Error('SMS_WEBHOOK_MODE=simulator is not allowed in production');
    }
    if (value.SMS_WEBHOOK_MODE === 'webhook' && value.SMS_WEBHOOK_SECRET.length < 16) {
      throw new Error('SMS_WEBHOOK_SECRET (min 16 chars) is required when SMS_WEBHOOK_MODE=webhook in production');
    }
    if (value.CORS_ORIGINS.split(',').includes('*')) {
      throw new Error('Wildcard CORS is not allowed in production');
    }
    if (!value.DB_ALLOW_INSECURE) {
      const url = new URL(value.DATABASE_URL);
      const sslmode = url.searchParams.get('sslmode')?.toLowerCase();
      if (sslmode !== 'require' && sslmode !== 'verify-full') {
        throw new Error('Production DATABASE_URL must include sslmode=require or sslmode=verify-full unless DB_ALLOW_INSECURE=true');
      }
    }
  }
  return {
    ...value,
    mediaDirectory: resolve(value.MEDIA_DIRECTORY),
    origins: value.CORS_ORIGINS.split(',').map(v => v.trim()).filter(Boolean),
  };
}
export type AppConfig = ReturnType<typeof loadConfig>;
