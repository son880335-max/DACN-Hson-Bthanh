import { ApiError } from '../common/errors.js';
import { assertPublicDestination, DnsLookupFn } from './ssrf-guard.js';

export interface SmsGatewayOptions {
  apiUrl: string;
  username: string;
  password: string;
  simNumber?: number;
  timeoutMs?: number;
  fetchImpl?: typeof fetch;
  enforcePublicHost?: boolean;
  dnsLookupImpl?: DnsLookupFn;
}

/**
 * Client gọi REST API của Android SMS Gateway (capcom6/android-sms-gateway).
 * Tài liệu chuẩn: POST /3rdparty/v1/messages (HTTP Basic Auth)
 * Body: { phoneNumbers: ["+84..."], textMessage: { text: "..." }, simNumber?: 1|2 }
 */
export class AndroidSmsGatewayClient {
  private readonly fetchImpl: typeof fetch;
  private readonly timeoutMs: number;

  constructor(private readonly options: SmsGatewayOptions) {
    this.fetchImpl = options.fetchImpl ?? globalThis.fetch;
    this.timeoutMs = options.timeoutMs ?? 10_000;
  }

  async sendSms(phone: string, text: string): Promise<void> {
    if (this.options.enforcePublicHost) {
      await assertPublicDestination(this.options.apiUrl, this.options.dnsLookupImpl);
    }

    const authToken = Buffer.from(
      `${this.options.username}:${this.options.password}`,
      'utf8'
    ).toString('base64');

    const payload: Record<string, unknown> = {
      phoneNumbers: [phone],
      textMessage: { text },
    };
    if (this.options.simNumber) {
      payload.simNumber = this.options.simNumber;
    }

    let response: Response;
    try {
      response = await this.fetchImpl(this.options.apiUrl, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Basic ${authToken}`,
        },
        body: JSON.stringify(payload),
        redirect: 'error',
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch {
      throw new ApiError(
        503,
        'SMS_GATEWAY_UNAVAILABLE',
        'Không kết nối được tới cổng gửi SMS. Vui lòng thử lại sau ít phút.'
      );
    }

    if (!response.ok) {
      throw new ApiError(
        502,
        'SMS_GATEWAY_DELIVERY_FAILED',
        'Cổng gửi SMS tạm thời không phản hồi thành công. Vui lòng thử lại sau.'
      );
    }
  }
}
