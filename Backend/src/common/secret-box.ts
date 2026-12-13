import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes } from 'node:crypto';
import { ApiError } from './errors.js';

const V1_PREFIX = 'v1';
const V2_PREFIX = 'v2';
const V2_HKDF_INFO = Buffer.from('dacn:system_settings:aes-256-gcm:v2', 'utf8');

let warnedKeyReuse = false;

function deriveKeyV1(keyMaterial: string): Buffer {
  return createHash('sha256').update(keyMaterial, 'utf8').digest();
}

function deriveKeyV2(keyMaterial: string, salt: Buffer): Buffer {
  return Buffer.from(hkdfSync('sha256', Buffer.from(keyMaterial, 'utf8'), salt, V2_HKDF_INFO, 32));
}

export function resolveSettingsKeyMaterial(
  config: { NODE_ENV: string; SETTINGS_ENCRYPTION_KEY?: string; JWT_SECRET?: string },
): string {
  const dedicated = (config.SETTINGS_ENCRYPTION_KEY || '').trim();
  if (dedicated.length >= 16) return dedicated;
  const fallback = (config.JWT_SECRET || '').trim();
  if (fallback.length >= 16) {
    if (config.NODE_ENV === 'production' && !warnedKeyReuse) {
      warnedKeyReuse = true;
      console.warn(
        'Khuyến nghị bảo mật: nên cấu hình biến môi trường SETTINGS_ENCRYPTION_KEY tách biệt khỏi JWT_SECRET.',
      );
    }
    return fallback;
  }
  if (config.NODE_ENV === 'production') {
    throw new ApiError(
      500,
      'SETTINGS_ENCRYPTION_KEY_MISSING',
      'Máy chủ chưa cấu hình khóa bảo mật SETTINGS_ENCRYPTION_KEY hoặc JWT_SECRET.',
    );
  }
  return 'dacn-local-dev-settings-encryption-key';
}

export function encryptSecret(plaintext: string, keyMaterial: string): string {
  const salt = randomBytes(16);
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', deriveKeyV2(keyMaterial, salt), iv);
  const encrypted = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `${V2_PREFIX}:${salt.toString('base64')}:${iv.toString('base64')}:${tag.toString('base64')}:${encrypted.toString('base64')}`;
}

export function decryptSecret(payload: string, keyMaterial: string): string {
  if (!payload) return '';
  if (payload.startsWith(`${V2_PREFIX}:`)) {
    const parts = payload.split(':');
    if (parts.length !== 5) return '';
    const [, saltB64, ivB64, tagB64, dataB64] = parts;
    if (!saltB64 || !ivB64 || !tagB64 || !dataB64) return '';
    try {
      const salt = Buffer.from(saltB64, 'base64');
      const iv = Buffer.from(ivB64, 'base64');
      const tag = Buffer.from(tagB64, 'base64');
      const data = Buffer.from(dataB64, 'base64');
      const decipher = createDecipheriv('aes-256-gcm', deriveKeyV2(keyMaterial, salt), iv);
      decipher.setAuthTag(tag);
      return Buffer.concat([decipher.update(data), decipher.final()]).toString('utf8');
    } catch {
      return '';
    }
  }
  if (payload.startsWith(`${V1_PREFIX}:`)) {
    const parts = payload.split(':');
    if (parts.length !== 4) return '';
    const [, ivB64, tagB64, dataB64] = parts;
    if (!ivB64 || !tagB64 || !dataB64) return '';
    try {
      const iv = Buffer.from(ivB64, 'base64');
      const tag = Buffer.from(tagB64, 'base64');
      const data = Buffer.from(dataB64, 'base64');
      const decipher = createDecipheriv('aes-256-gcm', deriveKeyV1(keyMaterial), iv);
      decipher.setAuthTag(tag);
      return Buffer.concat([decipher.update(data), decipher.final()]).toString('utf8');
    } catch {
      return '';
    }
  }
  return '';
}
