import { createHash, randomBytes, randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import { Algorithm, hash, verify } from '@node-rs/argon2';
import { parsePhoneNumberFromString } from 'libphonenumber-js';
import { z } from 'zod';
import { AppConfig } from '../common/config.js';
import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';
import { BoundedRateMap } from '../common/rate-limit-map.js';
import { OtpPurpose, PhoneVerifier, NotConfiguredPhoneVerifier } from './phone-verifier.js';
import { validatePassword } from './common-passwords.js';

export const ADMIN_PERMISSIONS = [
  'requests:read',
  'requests:review',
  'teams:manage',
  'accounts:manage',
  'settings:manage',
  'audit:read',
  'reports:export',
] as const;

export const DEFAULT_NOTIFICATION_PREFERENCES = {
  requestUpdates: true,
  needsInfoAlerts: true,
  taskChanges: true,
  floodAlerts: true,
} as const;

export const notificationPreferencesSchema = z.object({
  requestUpdates: z.boolean(),
  needsInfoAlerts: z.boolean(),
  taskChanges: z.boolean(),
  floodAlerts: z.boolean(),
}).strict();

export type Role = 'citizen' | 'rescue' | 'admin';
export interface Actor {
  id: string; phone: string | null; email: string | null; displayName: string; role: Role; permissions: string[];
  verified: boolean; teamApproved: boolean; testAccount: boolean;
}

export const passwordOptions = { algorithm: Algorithm.Argon2id, memoryCost: 19456, timeCost: 2, parallelism: 1 };
export const tokenHash = (token: string) => createHash('sha256').update(token).digest('hex');
export function normalizePhone(value: string) {
  const phone = parsePhoneNumberFromString(value.trim(), 'VN');
  if (!phone?.isValid()) throw new ApiError(422, 'INVALID_PHONE', 'Số điện thoại chưa hợp lệ.');
  return phone.number;
}
export function normalizeEmail(value: string) {
  return z.string().trim().toLowerCase().email('Địa chỉ email chưa hợp lệ.').max(120).parse(value);
}

export class AuthService {
  private readonly dummyHash = hash(randomBytes(32).toString('hex'), passwordOptions);
  readonly pairFailures = new BoundedRateMap();
  readonly phoneFailures = new BoundedRateMap();
  private readonly adminLastSeen = new Map<string, number>();
  constructor(
    private readonly db: Database,
    private readonly config: AppConfig,
    private readonly verifier: PhoneVerifier = new NotConfiguredPhoneVerifier()
  ) {}
  private actor(row: any): Actor {
    return { id: row.id, phone: row.phone ?? null, email: row.email ?? null, displayName: row.display_name, role: row.role,
      permissions: row.permissions, verified: !!row.phone_verified_at,
      teamApproved: row.team_approved, testAccount: row.is_test_account };
  }
  async login(input: unknown, ip = '127.0.0.1') {
    const data = z.object({
      identifier: z.string().trim().min(1).max(120).optional(),
      phone: z.string().trim().min(1).max(120).optional(),
      email: z.string().trim().min(1).max(120).optional(),
      password: z.string().min(1).max(1024),
    }).strict().refine(
      v => Boolean(v.identifier || v.phone || v.email),
      { message: 'Vui lòng nhập email hoặc số điện thoại.' },
    ).parse(input);
    const rawId = (data.identifier ?? data.email ?? data.phone ?? '').trim();
    const isEmailLogin = Boolean(data.email) || rawId.includes('@');
    const accountKey = isEmailLogin ? normalizeEmail(rawId) : normalizePhone(rawId);
    const rateSubject = isEmailLogin ? `email:${accountKey}` : accountKey;
    const clientIp = ip || '127.0.0.1';
    const pairKey = `${rateSubject}:${clientIp}`;
    const now = Date.now();

    this.pairFailures.prune(now);
    this.phoneFailures.prune(now);

    const pair = this.pairFailures.get(pairKey);
    if (pair && pair.count >= 5 && pair.resetAt > now) {
      const retryAfter = Math.max(1, Math.ceil((pair.resetAt - now) / 1000));
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử đăng nhập không thành công. Hãy thử lại sau.', {
        'Retry-After': retryAfter,
      });
    }

    const phoneEntry = this.phoneFailures.get(rateSubject);
    if (phoneEntry && phoneEntry.count >= 20 && phoneEntry.resetAt > now) {
      const retryAfter = Math.max(1, Math.ceil((phoneEntry.resetAt - now) / 1000));
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử đăng nhập không thành công. Hãy thử lại sau.', {
        'Retry-After': retryAfter,
      });
    }

    const result = await this.db.pool.query(
      isEmailLogin
        ? 'SELECT * FROM accounts WHERE LOWER(email)=$1 AND deleted_at IS NULL'
        : 'SELECT * FROM accounts WHERE phone=$1 AND deleted_at IS NULL',
      [accountKey]
    );
    const row = result.rows[0];
    const valid = await verify(row?.password_hash ?? await this.dummyHash, data.password).catch(() => false);
    if (!row || !valid || row.locked_at || row.deleted_at || (this.config.NODE_ENV === 'production' && row.is_test_account)) {
      const pairEntry = this.pairFailures.get(pairKey) ?? { count: 0, resetAt: now + 15 * 60_000 };
      pairEntry.count++;
      this.pairFailures.set(pairKey, pairEntry, now);

      const pEntry = this.phoneFailures.get(rateSubject) ?? { count: 0, resetAt: now + 15 * 60_000 };
      pEntry.count++;
      this.phoneFailures.set(rateSubject, pEntry, now);

      throw new ApiError(
        401,
        'INVALID_CREDENTIALS',
        isEmailLogin ? 'Email hoặc mật khẩu không đúng.' : 'Số điện thoại hoặc mật khẩu không đúng.',
      );
    }

    this.pairFailures.delete(pairKey);
    if (!row.phone_verified_at) {
      throw new ApiError(
        403,
        'PHONE_NOT_VERIFIED',
        isEmailLogin ? 'Tài khoản chưa được kích hoạt.' : 'Tài khoản chưa được xác minh số điện thoại.',
      );
    }
    const token = randomBytes(32).toString('base64url');
    const sessionHours = row.role === 'admin'
      ? Math.min(this.config.SESSION_HOURS, this.config.ADMIN_SESSION_HOURS)
      : this.config.SESSION_HOURS;
    const expiresAt = new Date(Date.now() + sessionHours * 3600_000);
    const hashValue = tokenHash(token);
    await this.db.pool.query('INSERT INTO sessions(token_hash,account_id,expires_at) VALUES($1,$2,$3)', [hashValue, row.id, expiresAt]);
    if (row.role === 'admin') {
      this.touchAdminSession(hashValue, Date.now());
    }
    return { token, expiresAt: expiresAt.toISOString(), account: this.actor(row) };
  }
  async register(input: unknown, ip = '127.0.0.1') {
    if (!(await this.isVerificationConfigured())) {
      await this.verifier.start('unconfigured', 'unconfigured');
    }

    const data = z.object({
      phone: z.string().min(1).max(40),
      displayName: z.string().trim().min(2, 'Họ và tên cần ít nhất 2 ký tự.').max(80, 'Họ và tên không được vượt quá 80 ký tự.'),
      password: z.string().min(1).max(1024),
      consentVersion: z.string().trim().min(1).max(50).optional(),
    }).strict().parse(input);

    const phone = normalizePhone(data.phone);
    const clientIp = ip || '127.0.0.1';
    const pairKey = `${phone}:${clientIp}`;
    const now = Date.now();

    this.pairFailures.prune(now);
    this.phoneFailures.prune(now);

    const pair = this.pairFailures.get(pairKey);
    if (pair && pair.count >= 5 && pair.resetAt > now) {
      const retryAfter = Math.max(1, Math.ceil((pair.resetAt - now) / 1000));
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử. Hãy thử lại sau.', {
        'Retry-After': retryAfter,
      });
    }

    const phoneEntry = this.phoneFailures.get(phone);
    if (phoneEntry && phoneEntry.count >= 20 && phoneEntry.resetAt > now) {
      const retryAfter = Math.max(1, Math.ceil((phoneEntry.resetAt - now) / 1000));
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử. Hãy thử lại sau.', {
        'Retry-After': retryAfter,
      });
    }

    validatePassword(data.password, phone, data.phone);

    const existing = await this.db.pool.query('SELECT id, phone_verified_at FROM accounts WHERE phone=$1', [phone]);
    if (await this.hasOtpSender()) {
      const canSend = !existing.rowCount || !existing.rows[0].phone_verified_at;
      if (!existing.rowCount) {
        const accountId = randomUUID();
        const passwordHash = await hash(data.password, passwordOptions);
        await this.db.pool.query(
          `INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,is_test_account,consent_version,consented_at,consent_withdrawn_at)
           VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,NULL)`,
          [accountId, phone, data.displayName, passwordHash, 'citizen', [], this.config.NODE_ENV !== 'production', data.consentVersion ?? null, data.consentVersion ? new Date() : null]
        );
      }
      const otpMeta = await this.issueOtp(phone, 'register', canSend);
      return { accepted: true, verification: 'pending', ...otpMeta };
    }

    if (existing.rowCount) {
      const probeId = randomUUID();
      const vResult = await this.verifier.start(probeId, phone);
      return { accepted: true, verification: vResult };
    }

    const accountId = randomUUID();
    const passwordHash = await hash(data.password, passwordOptions);
    await this.db.pool.query(
      `INSERT INTO accounts(id,phone,display_name,password_hash,role,permissions,is_test_account,consent_version,consented_at,consent_withdrawn_at)
       VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,NULL)`,
      [accountId, phone, data.displayName, passwordHash, 'citizen', [], this.config.NODE_ENV !== 'production', data.consentVersion ?? null, data.consentVersion ? new Date() : null]
    );

    const verification = await this.verifier.start(accountId, phone);
    return { accepted: true, verification };
  }
  public async issueRegistrationOtp(phone: string, shouldPersist: boolean) {
    return this.issueOtp(phone, 'register', shouldPersist);
  }
  public async hasOtpSender() {
    if (this.verifier.isOtpReady) {
      return this.verifier.isOtpReady();
    }
    return !!this.verifier.sendOtp;
  }
  public async isVerificationConfigured() {
    if (this.verifier instanceof NotConfiguredPhoneVerifier) return false;
    if (this.verifier.isOtpReady) {
      return this.verifier.isOtpReady();
    }
    return true;
  }
  public async startVerification(accountId: string, phone: string) {
    return this.verifier.start(accountId, phone);
  }
  async getOtpLimits() {
    const result = await this.db.pool.query(`SELECT value FROM system_settings WHERE key='otp_limits'`);
    const row = result.rows[0]?.value ?? {};
    return {
      maxSendsPerHour: Number(row.maxSendsPerHour ?? 5),
      maxSendsPerDay: Number(row.maxSendsPerDay ?? 15),
      resendCooldownSeconds: Number(row.resendCooldownSeconds ?? 60),
      ttlMinutes: Number(row.ttlMinutes ?? 5),
      maxVerifyAttempts: Number(row.maxVerifyAttempts ?? 5),
    };
  }
  async updateOtpLimits(actor: Actor, input: unknown) {
    requireAdmin(actor, 'settings:manage');
    const data = z.object({
      maxSendsPerHour: z.number().int().min(1).max(50),
      maxSendsPerDay: z.number().int().min(1).max(200),
      resendCooldownSeconds: z.number().int().min(10).max(600),
      ttlMinutes: z.number().int().min(1).max(30),
      maxVerifyAttempts: z.number().int().min(3).max(10),
    }).strict().refine(v => v.maxSendsPerDay >= v.maxSendsPerHour, {
      message: 'Giới hạn gửi theo ngày phải lớn hơn hoặc bằng giới hạn theo giờ.',
    }).parse(input);
    await this.db.pool.query(
      `INSERT INTO system_settings(key,value,updated_by,updated_at) VALUES('otp_limits',$1::jsonb,$2,clock_timestamp())
       ON CONFLICT(key) DO UPDATE SET value=EXCLUDED.value, updated_by=EXCLUDED.updated_by, updated_at=clock_timestamp()`,
      [JSON.stringify(data), actor.id]
    );
    return data;
  }
  private async issueOtp(phone: string, purpose: OtpPurpose, shouldPersist: boolean) {
    if (!(await this.hasOtpSender()) || !this.verifier.sendOtp) {
      throw new ApiError(503, 'SMS_PROVIDER_NOT_CONFIGURED', 'Chức năng gửi OTP chưa được cấu hình.');
    }
    const limits = await this.getOtpLimits();
    const recent = await this.db.pool.query(
      `SELECT
         MAX(created_at) AS last_at,
         COUNT(*) FILTER (WHERE created_at > clock_timestamp() - interval '1 hour')::int AS hour_count,
         COUNT(*) FILTER (WHERE created_at > clock_timestamp() - interval '24 hours')::int AS day_count
       FROM otp_challenges WHERE phone=$1`,
      [phone]
    );
    const stats = recent.rows[0];
    if (stats?.last_at) {
      const elapsedSeconds = Math.floor((Date.now() - new Date(stats.last_at).getTime()) / 1000);
      if (elapsedSeconds < limits.resendCooldownSeconds) {
        const wait = Math.max(1, limits.resendCooldownSeconds - elapsedSeconds);
        throw new ApiError(429, 'OTP_RATE_LIMITED', `Vui lòng chờ ${wait} giây trước khi yêu cầu mã OTP mới.`, {
          'Retry-After': wait,
        });
      }
    }
    if ((stats?.hour_count ?? 0) >= limits.maxSendsPerHour || (stats?.day_count ?? 0) >= limits.maxSendsPerDay) {
      throw new ApiError(429, 'OTP_RATE_LIMITED', 'Số điện thoại đã vượt quá giới hạn gửi mã OTP cho phép. Vui lòng thử lại sau.', {
        'Retry-After': 300,
      });
    }
    if (shouldPersist) {
      const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
      const salt = randomBytes(16).toString('hex');
      const codeHash = createHash('sha256').update(`${salt}:${code}`).digest('hex');
      const expiresAt = new Date(Date.now() + limits.ttlMinutes * 60_000);
      await this.db.transaction(async sql => {
        await sql.query(
          `UPDATE otp_challenges SET consumed_at=clock_timestamp()
           WHERE phone=$1 AND purpose=$2 AND consumed_at IS NULL`,
          [phone, purpose]
        );
        await sql.query(
          `INSERT INTO otp_challenges(id,phone,purpose,code_salt,code_hash,expires_at,max_attempts)
           VALUES($1,$2,$3,$4,$5,$6,$7)`,
          [randomUUID(), phone, purpose, salt, codeHash, expiresAt, limits.maxVerifyAttempts]
        );
      });
      await this.verifier.sendOtp({ phone, purpose, code, expiresAt });
    }
    return {
      resendAfterSeconds: limits.resendCooldownSeconds,
      expiresInSeconds: limits.ttlMinutes * 60,
    };
  }
  private async consumeOtp(phone: string, purpose: OtpPurpose, otp: string) {
    const result = await this.db.pool.query(
      `SELECT * FROM otp_challenges WHERE phone=$1 AND purpose=$2 ORDER BY created_at DESC LIMIT 1`,
      [phone, purpose]
    );
    const row = result.rows[0];
    if (!row || row.consumed_at) {
      throw new ApiError(422, 'OTP_NOT_FOUND', 'Chưa có mã OTP hợp lệ. Vui lòng yêu cầu gửi lại mã mới.');
    }
    if (new Date(row.expires_at).getTime() <= Date.now()) {
      throw new ApiError(422, 'OTP_EXPIRED', 'Mã OTP đã hết hạn. Vui lòng yêu cầu gửi lại mã mới.');
    }
    if (row.attempts >= row.max_attempts) {
      throw new ApiError(429, 'OTP_TOO_MANY_ATTEMPTS', 'Bạn đã nhập sai mã OTP quá số lần cho phép. Vui lòng yêu cầu mã mới.');
    }
    const candidateHash = createHash('sha256').update(`${row.code_salt}:${otp}`).digest('hex');
    const matched = timingSafeEqual(Buffer.from(candidateHash, 'hex'), Buffer.from(row.code_hash, 'hex'));
    if (!matched) {
      const updated = (await this.db.pool.query(
        'UPDATE otp_challenges SET attempts=attempts+1 WHERE id=$1 RETURNING attempts, max_attempts',
        [row.id]
      )).rows[0];
      const remaining = Math.max(0, updated.max_attempts - updated.attempts);
      if (remaining === 0) {
        throw new ApiError(429, 'OTP_TOO_MANY_ATTEMPTS', 'Bạn đã nhập sai mã OTP quá số lần cho phép. Vui lòng yêu cầu mã mới.');
      }
      throw new ApiError(422, 'INVALID_OTP', `Mã OTP không đúng. Bạn còn ${remaining} lần thử.`);
    }
    return row.id as string;
  }
  async resendOtp(input: unknown) {
    if (!(await this.hasOtpSender())) {
      throw new ApiError(503, 'SMS_PROVIDER_NOT_CONFIGURED', 'Chức năng gửi OTP chưa được cấu hình.');
    }
    const data = z.object({
      phone: z.string().min(1).max(40),
      purpose: z.enum(['register', 'reset_password']).default('register'),
    }).strict().parse(input);
    const phone = normalizePhone(data.phone);
    const acc = (await this.db.pool.query(
      'SELECT id, phone_verified_at, locked_at, is_test_account FROM accounts WHERE phone=$1',
      [phone]
    )).rows[0];
    const shouldPersist = data.purpose === 'register'
      ? !!(acc && !acc.phone_verified_at)
      : !!(acc && acc.phone_verified_at && !acc.locked_at && !(this.config.NODE_ENV === 'production' && acc.is_test_account));
    const otpMeta = await this.issueOtp(phone, data.purpose, shouldPersist);
    return { accepted: true, ...otpMeta };
  }
  async verifyOtp(input: unknown) {
    if (!(await this.hasOtpSender())) {
      throw new ApiError(503, 'SMS_PROVIDER_NOT_CONFIGURED', 'Chức năng xác minh số điện thoại chưa bật ở bản này.');
    }
    const data = z.object({
      phone: z.string().min(1).max(40),
      otp: z.string().trim().regex(/^\d{6}$/, 'Mã OTP phải gồm 6 chữ số.'),
    }).strict().parse(input);
    const phone = normalizePhone(data.phone);
    const challengeId = await this.consumeOtp(phone, 'register', data.otp);
    await this.db.transaction(async sql => {
      await sql.query('UPDATE otp_challenges SET consumed_at=clock_timestamp() WHERE id=$1', [challengeId]);
      await sql.query('UPDATE accounts SET phone_verified_at=COALESCE(phone_verified_at, clock_timestamp()) WHERE phone=$1', [phone]);
    });
    return { verified: true };
  }
  async requestPasswordRecovery(input: unknown, ip = '127.0.0.1') {
    if (!(await this.hasOtpSender())) {
      throw new ApiError(503, 'SMS_PROVIDER_NOT_CONFIGURED', 'Chức năng khôi phục mật khẩu qua OTP chưa được cấu hình.');
    }
    const data = z.object({ phone: z.string().min(1).max(40) }).strict().parse(input);
    const phone = normalizePhone(data.phone);
    const clientIp = ip || '127.0.0.1';
    const pairKey = `${phone}:${clientIp}`;
    const now = Date.now();
    const pair = this.pairFailures.get(pairKey);
    if (pair && pair.count >= 5 && pair.resetAt > now) {
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử. Hãy thử lại sau.', {
        'Retry-After': Math.max(1, Math.ceil((pair.resetAt - now) / 1000)),
      });
    }
    const acc = (await this.db.pool.query(
      'SELECT id, phone_verified_at, locked_at, is_test_account FROM accounts WHERE phone=$1',
      [phone]
    )).rows[0];
    const shouldPersist = !!(acc && acc.phone_verified_at && !acc.locked_at && !(this.config.NODE_ENV === 'production' && acc.is_test_account));
    const otpMeta = await this.issueOtp(phone, 'reset_password', shouldPersist);
    return { accepted: true, verification: 'pending', ...otpMeta };
  }
  async confirmPasswordRecovery(input: unknown) {
    if (!(await this.hasOtpSender())) {
      throw new ApiError(503, 'SMS_PROVIDER_NOT_CONFIGURED', 'Chức năng khôi phục mật khẩu qua OTP chưa được cấu hình.');
    }
    const data = z.object({
      phone: z.string().min(1).max(40),
      otp: z.string().trim().regex(/^\d{6}$/, 'Mã OTP phải gồm 6 chữ số.'),
      newPassword: z.string().min(1).max(1024),
    }).strict().parse(input);
    const phone = normalizePhone(data.phone);
    validatePassword(data.newPassword, phone);
    const challengeId = await this.consumeOtp(phone, 'reset_password', data.otp);
    const newHash = await hash(data.newPassword, passwordOptions);
    await this.db.transaction(async sql => {
      await sql.query('UPDATE otp_challenges SET consumed_at=clock_timestamp() WHERE id=$1', [challengeId]);
      const updated = await sql.query(
        'UPDATE accounts SET password_hash=$1 WHERE phone=$2 AND locked_at IS NULL RETURNING id',
        [newHash, phone]
      );
      if (updated.rowCount) {
        await sql.query(
          'UPDATE sessions SET revoked_at=clock_timestamp() WHERE account_id=$1 AND revoked_at IS NULL',
          [updated.rows[0].id]
        );
      }
    });
    return { reset: true };
  }
  async changePassword(actor: Actor, authorization: string, input: unknown, ip = '127.0.0.1') {
    const data = z.object({
      currentPassword: z.string().min(1).max(1024),
      newPassword: z.string().min(1).max(1024),
    }).strict().parse(input);

    const rateSubject = actor.phone ?? actor.email ?? actor.id;
    const clientIp = ip || '127.0.0.1';
    const pairKey = `${rateSubject}:${clientIp}`;
    const now = Date.now();

    this.pairFailures.prune(now);
    this.phoneFailures.prune(now);

    const pair = this.pairFailures.get(pairKey);
    if (pair && pair.count >= 5 && pair.resetAt > now) {
      const retryAfter = Math.max(1, Math.ceil((pair.resetAt - now) / 1000));
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử. Hãy thử lại sau.', {
        'Retry-After': retryAfter,
      });
    }

    const phoneEntry = this.phoneFailures.get(rateSubject);
    if (phoneEntry && phoneEntry.count >= 20 && phoneEntry.resetAt > now) {
      const retryAfter = Math.max(1, Math.ceil((phoneEntry.resetAt - now) / 1000));
      throw new ApiError(429, 'RATE_LIMITED', 'Có quá nhiều lần thử. Hãy thử lại sau.', {
        'Retry-After': retryAfter,
      });
    }

    const result = await this.db.pool.query('SELECT password_hash FROM accounts WHERE id=$1', [actor.id]);
    const row = result.rows[0];
    const valid = await verify(row?.password_hash ?? await this.dummyHash, data.currentPassword).catch(() => false);
    if (!row || !valid) {
      const pairEntry = this.pairFailures.get(pairKey) ?? { count: 0, resetAt: now + 15 * 60_000 };
      pairEntry.count++;
      this.pairFailures.set(pairKey, pairEntry, now);

      const pEntry = this.phoneFailures.get(rateSubject) ?? { count: 0, resetAt: now + 15 * 60_000 };
      pEntry.count++;
      this.phoneFailures.set(rateSubject, pEntry, now);

      throw new ApiError(401, 'INVALID_CREDENTIALS', 'Mật khẩu hiện tại không đúng.');
    }

    this.pairFailures.delete(pairKey);
    validatePassword(data.newPassword, actor.phone ?? undefined, undefined, actor.email ?? undefined);

    const newHash = await hash(data.newPassword, passwordOptions);
    await this.db.pool.query('UPDATE accounts SET password_hash=$1 WHERE id=$2', [newHash, actor.id]);

    const rawToken = authorization.startsWith('Bearer ') ? authorization.slice(7) : authorization;
    const currentTokenHash = tokenHash(rawToken);
    await this.db.pool.query(
      'UPDATE sessions SET revoked_at=clock_timestamp() WHERE account_id=$1 AND token_hash != $2 AND revoked_at IS NULL',
      [actor.id, currentTokenHash]
    );

    return { updated: true };
  }
  async updateProfile(actor: Actor, input: unknown) {
    const data = z.object({
      displayName: z.string().trim().min(2, 'Tên hiển thị cần ít nhất 2 ký tự.').max(80, 'Tên hiển thị không được vượt quá 80 ký tự.'),
    }).strict().parse(input);

    const result = await this.db.pool.query(
      'UPDATE accounts SET display_name=$1 WHERE id=$2 RETURNING *',
      [data.displayName, actor.id]
    );
    return this.actor(result.rows[0]);
  }
  private touchAdminSession(hashValue: string, nowMs: number) {
    if (this.adminLastSeen.size >= 5000) {
      const cutoff = nowMs - this.config.ADMIN_IDLE_TIMEOUT_MINUTES * 60_000;
      for (const [k, ts] of this.adminLastSeen.entries()) {
        if (ts < cutoff) this.adminLastSeen.delete(k);
      }
      if (this.adminLastSeen.size >= 5000) {
        const oldest = this.adminLastSeen.keys().next().value;
        if (oldest !== undefined) this.adminLastSeen.delete(oldest);
      }
    }
    this.adminLastSeen.set(hashValue, nowMs);
  }
  async authenticate(authorization?: string, options?: { allowUnapprovedTeam?: boolean }): Promise<Actor> {
    const match = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(authorization ?? '');
    if (!match?.[1]) throw new ApiError(401, 'UNAUTHENTICATED', 'Hãy đăng nhập để tiếp tục.');
    const hashValue = tokenHash(match[1]);
    const result = await this.db.pool.query(`SELECT a.* FROM accounts a JOIN sessions s ON s.account_id=a.id
      WHERE s.token_hash=$1 AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp() AND a.locked_at IS NULL AND a.deleted_at IS NULL`, [hashValue]);
    const row = result.rows[0];
    if (!row || (this.config.NODE_ENV === 'production' && row.is_test_account)) {
      throw new ApiError(401, 'SESSION_EXPIRED', 'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.');
    }
    const actor = this.actor(row);
    if (actor.role === 'admin') {
      const nowMs = Date.now();
      const idleLimitMs = this.config.ADMIN_IDLE_TIMEOUT_MINUTES * 60_000;
      const lastSeen = this.adminLastSeen.get(hashValue);
      if (lastSeen !== undefined && nowMs - lastSeen > idleLimitMs) {
        this.adminLastSeen.delete(hashValue);
        await this.db.pool.query(
          'UPDATE sessions SET revoked_at=clock_timestamp() WHERE token_hash=$1 AND revoked_at IS NULL',
          [hashValue],
        );
        throw new ApiError(401, 'SESSION_EXPIRED', 'Phiên quản trị đã hết hạn do không hoạt động. Hãy đăng nhập lại.');
      }
      this.touchAdminSession(hashValue, nowMs);
    }
    if (!actor.verified) throw new ApiError(403, 'PHONE_NOT_VERIFIED', 'Tài khoản chưa được xác minh.');
    if (actor.role === 'rescue' && !actor.teamApproved && !options?.allowUnapprovedTeam) {
      throw new ApiError(403, 'TEAM_NOT_APPROVED', 'Đội chưa đủ quyền hoạt động.');
    }
    return actor;
  }
  async logout(authorization: string) {
    const token = authorization.slice(7);
    const hashValue = tokenHash(token);
    this.adminLastSeen.delete(hashValue);
    await this.db.pool.query('UPDATE sessions SET revoked_at=clock_timestamp() WHERE token_hash=$1 AND revoked_at IS NULL', [hashValue]);
  }
  async recordConsent(actor: Actor, body: unknown) {
    const parsed = z.object({
      version: z.string().trim().min(1).max(50),
    }).parse(body);
    const result = await this.db.pool.query(
      `UPDATE accounts SET consent_version=$1, consented_at=clock_timestamp(), consent_withdrawn_at=NULL WHERE id=$2 RETURNING consent_version, consented_at`,
      [parsed.version, actor.id]
    );
    return {
      consented: true,
      consentVersion: result.rows[0]?.consent_version ?? parsed.version,
      consentedAt: result.rows[0]?.consented_at ?? new Date(),
    };
  }
  async withdrawConsent(actor: Actor) {
    const withdrawnAt = await this.db.transaction(async sql => {
      const updated = await sql.query(
        `UPDATE accounts
         SET consent_version = NULL, consent_withdrawn_at = clock_timestamp()
         WHERE id = $1
         RETURNING consent_withdrawn_at`,
        [actor.id],
      );
      await sql.query(
        `INSERT INTO admin_audit(actor_id, target_account_id, action, reason)
         VALUES ($1, $1, 'account.consent_withdrawn', 'Người dùng rút lại sự đồng ý xử lý dữ liệu cá nhân')`,
        [actor.id],
      );
      return updated.rows[0]?.consent_withdrawn_at ?? new Date();
    });
    return {
      withdrawn: true,
      withdrawnAt: new Date(withdrawnAt).toISOString(),
    };
  }
  async exportMyData(actor: Actor) {
    const [accRes, reqRes, teamRes, docsRes, auditRes] = await Promise.all([
      this.db.pool.query(
        `SELECT id, phone, email, display_name, role, permissions, phone_verified_at, team_approved,
                consent_version, consented_at, consent_withdrawn_at, notification_preferences, created_at
         FROM accounts WHERE id = $1`,
        [actor.id],
      ),
      this.db.pool.query(
        `SELECT id, stage, verification, revision, is_emergency, legal_basis, data,
                latitude, longitude, client_action_at, received_at, created_at, updated_at, cancelled_at
         FROM relief_requests WHERE owner_id = $1 ORDER BY created_at DESC LIMIT 200`,
        [actor.id],
      ),
      this.db.pool.query('SELECT * FROM rescue_teams WHERE account_id = $1', [actor.id]),
      this.db.pool.query(
        'SELECT id, title, original_name, mime_type, byte_length, created_at FROM team_documents WHERE team_id = $1 ORDER BY created_at ASC',
        [actor.id],
      ),
      this.db.pool.query(
        `SELECT aa.id, aa.request_id, aa.kind, aa.at, a.display_name AS actor_name, a.role AS actor_role
         FROM access_audit aa
         JOIN relief_requests r ON r.id = aa.request_id
         JOIN accounts a ON a.id = aa.actor_id
         WHERE r.owner_id = $1
         ORDER BY aa.at DESC LIMIT 100`,
        [actor.id],
      ),
    ]);
    const acc = accRes.rows[0];
    const teamRow = teamRes.rows[0];
    return {
      exportedAt: new Date().toISOString(),
      account: acc ? {
        id: acc.id,
        phone: acc.phone ?? null,
        email: acc.email ?? null,
        displayName: acc.display_name,
        role: acc.role,
        permissions: acc.permissions ?? [],
        verified: !!acc.phone_verified_at,
        phoneVerifiedAt: acc.phone_verified_at ? new Date(acc.phone_verified_at).toISOString() : null,
        teamApproved: !!acc.team_approved,
        consentVersion: acc.consent_version ?? null,
        consentedAt: acc.consented_at ? new Date(acc.consented_at).toISOString() : null,
        consentWithdrawnAt: acc.consent_withdrawn_at ? new Date(acc.consent_withdrawn_at).toISOString() : null,
        notificationPreferences: acc.notification_preferences ?? DEFAULT_NOTIFICATION_PREFERENCES,
        createdAt: new Date(acc.created_at).toISOString(),
      } : null,
      requests: reqRes.rows.map(r => ({
        id: r.id,
        stage: r.stage,
        verification: r.verification,
        revision: r.revision,
        isEmergency: Boolean(r.is_emergency),
        legalBasis: r.legal_basis ?? 'consent',
        data: r.data,
        latitude: Number(r.latitude),
        longitude: Number(r.longitude),
        clientActionAt: new Date(r.client_action_at).toISOString(),
        receivedAt: new Date(r.received_at).toISOString(),
        createdAt: new Date(r.created_at).toISOString(),
        updatedAt: new Date(r.updated_at).toISOString(),
        cancelledAt: r.cancelled_at ? new Date(r.cancelled_at).toISOString() : null,
      })),
      team: teamRow ? {
        accountId: teamRow.account_id,
        teamName: teamRow.team_name,
        leaderName: teamRow.leader_name,
        leaderIdNumber: teamRow.leader_id_number,
        contactPhone: teamRow.contact_phone,
        province: teamRow.province,
        communes: teamRow.communes ?? [],
        memberCount: teamRow.member_count,
        vehicles: teamRow.vehicles,
        supplies: teamRow.supplies,
        capabilities: teamRow.capabilities,
        status: teamRow.status,
        reviewReason: teamRow.review_reason ?? '',
        reviewedAt: teamRow.reviewed_at ? new Date(teamRow.reviewed_at).toISOString() : null,
        createdAt: new Date(teamRow.created_at).toISOString(),
        updatedAt: new Date(teamRow.updated_at).toISOString(),
        documents: docsRes.rows.map(d => ({
          id: d.id,
          title: d.title,
          originalName: d.original_name,
          mimeType: d.mime_type,
          byteLength: Number(d.byte_length),
          createdAt: new Date(d.created_at).toISOString(),
        })),
      } : null,
      recentAccessAudits: auditRes.rows.map(a => ({
        id: a.id,
        requestId: a.request_id,
        kind: a.kind,
        actorName: a.actor_name,
        actorRole: a.actor_role,
        at: new Date(a.at).toISOString(),
      })),
    };
  }
  async deleteAccount(actor: Actor, input: unknown) {
    const body = z.object({
      password: z.string().min(1).max(1024),
      confirmed: z.literal(true),
    }).strict().parse(input);

    const pwRes = await this.db.pool.query(
      'SELECT password_hash FROM accounts WHERE id = $1 AND deleted_at IS NULL',
      [actor.id],
    );
    const pwRow = pwRes.rows[0];
    const valid = await verify(pwRow?.password_hash ?? await this.dummyHash, body.password).catch(() => false);
    if (!pwRow || !valid) {
      throw new ApiError(401, 'INVALID_CREDENTIALS', 'Mật khẩu xác nhận không đúng.');
    }

    await this.db.transaction(async sql => {
      const acc = (await sql.query(
        'SELECT id, role, permissions, locked_at, deleted_at FROM accounts WHERE id = $1 FOR UPDATE',
        [actor.id],
      )).rows[0];
      if (!acc || acc.deleted_at) {
        throw new ApiError(404, 'ACCOUNT_NOT_FOUND', 'Không tìm thấy tài khoản.');
      }

      if (acc.role === 'citizen') {
        const openReq = await sql.query(
          `SELECT 1 FROM relief_requests r
           LEFT JOIN relief_requests p ON p.id = r.primary_request_id
           WHERE r.owner_id = $1
             AND COALESCE(p.stage, r.stage) IN ('waiting', 'accepted')
           LIMIT 1`,
          [actor.id],
        );
        if (openReq.rowCount) {
          throw new ApiError(
            409,
            'ACTIVE_WORK_EXISTS',
            'Bạn vẫn còn yêu cầu cứu trợ đang chờ hoặc đang được hỗ trợ. Vui lòng hủy hoặc chờ hoàn thành trước khi xóa tài khoản.',
          );
        }
      } else if (acc.role === 'rescue') {
        const activeAssign = await sql.query(
          'SELECT 1 FROM assignments WHERE rescuer_id = $1 AND ended_at IS NULL LIMIT 1',
          [actor.id],
        );
        if (activeAssign.rowCount) {
          throw new ApiError(
            409,
            'ACTIVE_WORK_EXISTS',
            'Đội cứu hộ vẫn còn nhiệm vụ đang phụ trách. Vui lòng hoàn thành hoặc trả nhiệm vụ trước khi xóa tài khoản.',
          );
        }
      } else if (acc.role === 'admin' && Array.isArray(acc.permissions) && acc.permissions.includes('accounts:manage')) {
        const activeAdmins = (await sql.query(
          `SELECT COUNT(*)::int AS total FROM accounts
           WHERE role = 'admin' AND locked_at IS NULL AND deleted_at IS NULL AND 'accounts:manage' = ANY(permissions)`,
        )).rows[0]?.total ?? 0;
        if (Number(activeAdmins) <= 1) {
          throw new ApiError(
            409,
            'ACTIVE_WORK_EXISTS',
            'Không thể xóa tài khoản quản trị cuối cùng đang có quyền quản lý tài khoản.',
          );
        }
      }

      await sql.query(
        `UPDATE accounts
         SET display_name = 'Tài khoản đã xóa',
             phone = 'deleted:' || id::text,
             email = NULL,
             password_hash = '!deleted',
             locked_at = clock_timestamp(),
             deleted_at = clock_timestamp(),
             consent_version = NULL,
             consent_withdrawn_at = COALESCE(consent_withdrawn_at, clock_timestamp()),
             sms_pin_salt = NULL,
             sms_pin_hash = NULL
         WHERE id = $1`,
        [actor.id],
      );

      await sql.query(
        'UPDATE sessions SET revoked_at = clock_timestamp() WHERE account_id = $1 AND revoked_at IS NULL',
        [actor.id],
      );

      await sql.query(
        `UPDATE relief_requests
         SET primary_request_id = NULL
         WHERE owner_id = $1 AND primary_request_id IS NOT NULL AND stage <> 'cancelled'`,
        [actor.id],
      );

      await sql.query(
        `UPDATE relief_requests
         SET data = jsonb_set(
               jsonb_set(
                 jsonb_set(
                   data,
                   '{address}', '"[Đã ẩn do tài khoản bị xóa]"'::jsonb, true
                 ),
                 '{landmark}', '""'::jsonb, true
               ),
               '{description}', '"[Đã ẩn do tài khoản bị xóa]"'::jsonb, true
             ) - 'specialNotes' - 'specialNeedsNote',
             latitude = ROUND(latitude::numeric, 2)::double precision,
             longitude = ROUND(longitude::numeric, 2)::double precision,
             pii_redacted_at = COALESCE(pii_redacted_at, clock_timestamp())
         WHERE owner_id = $1`,
        [actor.id],
      );

      if (acc.role === 'rescue') {
        await sql.query(
          `UPDATE rescue_teams
           SET leader_name = 'Tài khoản đã xóa',
               leader_id_number = '',
               contact_phone = 'deleted:' || account_id::text,
               status = 'suspended',
               updated_at = clock_timestamp()
           WHERE account_id = $1`,
          [actor.id],
        );
      }

      await sql.query(
        `INSERT INTO admin_audit(actor_id, target_account_id, action, reason)
         VALUES ($1, $1, 'account.deleted', 'Người dùng yêu cầu xóa tài khoản và ẩn danh dữ liệu')`,
        [actor.id],
      );
    });

    return { deleted: true };
  }
  async getNotificationPreferences(actor: Actor) {
    const res = await this.db.pool.query(
      'SELECT notification_preferences FROM accounts WHERE id=$1',
      [actor.id]
    );
    const raw = res.rows[0]?.notification_preferences ?? {};
    return {
      requestUpdates: raw.requestUpdates ?? DEFAULT_NOTIFICATION_PREFERENCES.requestUpdates,
      needsInfoAlerts: raw.needsInfoAlerts ?? DEFAULT_NOTIFICATION_PREFERENCES.needsInfoAlerts,
      taskChanges: raw.taskChanges ?? DEFAULT_NOTIFICATION_PREFERENCES.taskChanges,
      floodAlerts: raw.floodAlerts ?? DEFAULT_NOTIFICATION_PREFERENCES.floodAlerts,
    };
  }
  async updateNotificationPreferences(actor: Actor, input: unknown) {
    const prefs = notificationPreferencesSchema.parse(input);
    const res = await this.db.pool.query(
      'UPDATE accounts SET notification_preferences=$2::jsonb WHERE id=$1 RETURNING notification_preferences',
      [actor.id, JSON.stringify(prefs)]
    );
    return res.rows[0]?.notification_preferences ?? prefs;
  }
}

export function requireRole(actor: Actor, role: Role) {
  if (actor.role !== role) throw new ApiError(403, 'FORBIDDEN', 'Bạn không có quyền thực hiện thao tác này.');
}
export function requireAdmin(actor: Actor, permission: string) {
  requireRole(actor, 'admin');
  if (!actor.permissions.includes(permission)) throw new ApiError(403, 'FORBIDDEN', 'Tài khoản quản trị chưa được cấp quyền này.');
}
