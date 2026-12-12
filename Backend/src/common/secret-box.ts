import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';
import { ApiError } from './errors.js';

const PREFIX = 'v1';

function deriveKey(keyMaterial: string): Buffer {
  return createHash('sha256').update(keyMaterial, 'utf8').digest();
}

export function resolveSettingsKeyMaterial(
  config: { NODE_ENV: string; SETTINGS_ENCRYPTION_KEY?: string; JWT_SECRET?: string },
): string {
  const key = (config.SETTINGS_ENCRYPTION_KEY || config.JWT_SECRET || '').trim();
  if (key.length >= 16) return key;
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
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', deriveKey(keyMaterial), iv);
  const encrypted = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `${PREFIX}:${iv.toString('base64')}:${tag.toString('base64')}:${encrypted.toString('base64')}`;
}

export function decryptSecret(payload: string, keyMaterial: string): string {
  if (!payload || !payload.startsWith(`${PREFIX}:`)) return '';
  const parts = payload.split(':');
  if (parts.length !== 4) return '';
  const [, ivB64, tagB64, dataB64] = parts;
  if (!ivB64 || !tagB64 || !dataB64) return '';
  try {
    const iv = Buffer.from(ivB64, 'base64');
    const tag = Buffer.from(tagB64, 'base64');
    const data = Buffer.from(dataB64, 'base64');
    const decipher = createDecipheriv('aes-256-gcm', deriveKey(keyMaterial), iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(data), decipher.final()]).toString('utf8');
  } catch {
    return '';
  }
}
