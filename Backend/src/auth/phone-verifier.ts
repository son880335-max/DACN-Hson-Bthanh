import { Database } from '../common/database.js';
import { ApiError } from '../common/errors.js';

export interface PhoneVerifier {
  start(accountId: string, phone: string): Promise<'verified' | 'pending'>;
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

export class NotConfiguredPhoneVerifier implements PhoneVerifier {
  async start(_accountId: string, _phone: string): Promise<'verified' | 'pending'> {
    throw new ApiError(
      503,
      'SMS_PROVIDER_NOT_CONFIGURED',
      'Đăng ký/xác minh số điện thoại thật chưa được cấu hình. Không có tài khoản nào được xác minh bởi thao tác này.'
    );
  }
}
