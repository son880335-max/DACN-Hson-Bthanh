import { lookup as dnsLookup } from 'node:dns/promises';
import { isIP } from 'node:net';
import { ApiError } from '../common/errors.js';

export type DnsLookupFn = (
  hostname: string,
  options: { all: true; verbatim: true },
) => Promise<Array<{ address: string; family: number }>>;

function isPrivateIpv4Octets(a: number, b: number, c: number, d: number): boolean {
  if ([a, b, c, d].some(n => !Number.isInteger(n) || n < 0 || n > 255)) return true;
  if (a === 0 || a === 10 || a === 127) return true;
  if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT 100.64.0.0/10
  if (a === 169 && b === 254) return true; // Link-local & cloud metadata
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 0 && (c === 0 || c === 2)) return true;
  if (a === 192 && b === 168) return true;
  if (a === 198 && (b === 18 || b === 19)) return true; // Benchmarking
  if (a === 198 && b === 51 && c === 100) return true; // TEST-NET-2
  if (a === 203 && b === 0 && c === 113) return true; // TEST-NET-3
  if (a >= 224) return true; // Multicast & reserved/broadcast
  return false;
}

export function isPrivateOrReservedIp(rawIp: string): boolean {
  const ip = rawIp.trim().toLowerCase().replace(/^\[|\]$/g, '').split('%')[0] ?? '';
  const family = isIP(ip);
  if (family === 4) {
    const parts = ip.split('.').map(Number);
    return isPrivateIpv4Octets(parts[0]!, parts[1]!, parts[2]!, parts[3]!);
  }
  if (family === 6) {
    if (ip === '::' || ip === '::1') return true;
    // IPv4-mapped IPv6 dotted form: ::ffff:127.0.0.1
    const dottedMapped = ip.match(/^::ffff:(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
    if (dottedMapped) {
      return isPrivateIpv4Octets(
        Number(dottedMapped[1]),
        Number(dottedMapped[2]),
        Number(dottedMapped[3]),
        Number(dottedMapped[4]),
      );
    }
    // IPv4-mapped IPv6 hex form: ::ffff:7f00:1 or 0:0:0:0:0:ffff:7f00:1
    const hexMapped = ip.match(/^(?:::(?:ffff:)?|(?:0+:){5}ffff:)([0-9a-f]{1,4}):([0-9a-f]{1,4})$/);
    if (hexMapped) {
      const hi = Number.parseInt(hexMapped[1]!, 16);
      const lo = Number.parseInt(hexMapped[2]!, 16);
      return isPrivateIpv4Octets((hi >> 8) & 0xff, hi & 0xff, (lo >> 8) & 0xff, lo & 0xff);
    }
    // Normalize first hextet
    const firstPart = ip.split(':')[0];
    if (firstPart) {
      const firstVal = Number.parseInt(firstPart, 16);
      if (Number.isFinite(firstVal)) {
        // fc00::/7 (Unique Local Address)
        if ((firstVal & 0xfe00) === 0xfc00) return true;
        // fe80::/10 (Link-local) & fec0::/10 (Site-local deprecated)
        if ((firstVal & 0xffc0) === 0xfe80 || (firstVal & 0xffc0) === 0xfec0) return true;
        // ff00::/8 (Multicast)
        if ((firstVal & 0xff00) === 0xff00) return true;
        // 0100::/64 (Discard-Only)
        if (firstVal === 0x0100) return true;
      }
    }
    if (ip.startsWith('2001:db8:') || ip.startsWith('2001:0db8:')) return true;
    return false;
  }
  return true;
}

export function isPrivateOrLocalHostname(hostname: string): boolean {
  const host = hostname.trim().toLowerCase().replace(/^\[|\]$/g, '').replace(/\.$/, '');
  if (
    !host ||
    host === 'localhost' ||
    host.endsWith('.localhost') ||
    host.endsWith('.local') ||
    host.endsWith('.internal') ||
    host.endsWith('.home.arpa')
  ) {
    return true;
  }
  if (isIP(host) !== 0) {
    return isPrivateOrReservedIp(host);
  }
  return false;
}

export async function assertPublicDestination(
  rawUrl: string,
  lookupImpl: DnsLookupFn = dnsLookup,
): Promise<void> {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Địa chỉ API SMS Gateway chưa đúng định dạng URL.');
  }
  const host = parsed.hostname.replace(/^\[|\]$/g, '');
  if (isPrivateOrLocalHostname(host)) {
    throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Không được trỏ URL SMS Gateway về địa chỉ mạng nội bộ.');
  }
  if (isIP(host) !== 0) {
    if (isPrivateOrReservedIp(host)) {
      throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Không được trỏ URL SMS Gateway về địa chỉ mạng nội bộ.');
    }
    return;
  }
  let records: Array<{ address: string; family: number }>;
  try {
    records = await lookupImpl(host, { all: true, verbatim: true });
  } catch {
    throw new ApiError(422, 'INVALID_GATEWAY_URL', 'Không phân giải được tên miền SMS Gateway.');
  }
  if (!records.length || records.some(r => isPrivateOrReservedIp(r.address))) {
    throw new ApiError(
      422,
      'INVALID_GATEWAY_URL',
      'Tên miền SMS Gateway phân giải về địa chỉ mạng nội bộ không được phép.',
    );
  }
}
