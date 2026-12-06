import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';

export type OtpPurpose = 'register' | 'reset_password';

export interface OtpDelivery {
  phone: string;
  purpose: OtpPurpose;
  code: string;
  expiresAt: Date;
}

export interface PhoneVerifier {
  start(accountId: string, phone: string): Promise<'verified' | 'pending'>;
  sendOtp?(delivery: OtpDelivery): Promise<void>;
}

export class AutoVerifyPhoneVerifier implements PhoneVerifier {
  constructor(private readonly db: Database) {}
  async start(accountId: string, _phone: string): Promise<'verified' | 'pending'> {
    await this.db.pool.query(
      'UPDATE accounts SET phone_verified_at=clock_timestamp() WHERE id=$1',
      [accountId]
    );
    return 'verified';
  }
}

export class ConsoleOtpPhoneVerifier implements PhoneVerifier {
  constructor(private readonly onSend?: (delivery: OtpDelivery) => void) {}
  async start(_accountId: string, _phone: string): Promise<'verified' | 'pending'> {
    return 'pending';
  }
  async sendOtp(delivery: OtpDelivery): Promise<void> {
    console.info(
      `[DEV OTP] phone=${delivery.phone} purpose=${delivery.purpose} code=${delivery.code} expiresAt=${delivery.expiresAt.toISOString()}`
    );
    this.onSend?.(delivery);
  }
}

export class NotConfiguredPhoneVerifier implements PhoneVerifier {
  async start(_accountId: string, _phone: string): Promise<'verified' | 'pending'> {
    throw new ApiError(
      503,
      'SMS_PROVIDER_NOT_CONFIGURED',
      'Đăng ký/xác minh số điện thoại thật chưa được cấu hình. Không có tài khoản nào được xác minh bởi thao tác này.'
    );
  }
}
