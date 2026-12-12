import type {
  Actor,
  AdminDashboardData,
  AdminStatisticsData,
  HazardZone,
  ManagedAccount,
  MapOverviewData,
  OfflineConflictItem,
  OtpLimits,
  PagedResponse,
  RequestDetail,
  RequestSummary,
  RescueTeamSummary,
  SimilarCandidate,
  SmsQueueItem,
  SmsSettings,
  SmsSettingsUpdateInput,
  UnifiedAuditItem,
} from '../types/api';

export const PAGE_SIZE = 50;

const TOKEN_KEY = 'cuutro_admin_token';

function resolveBaseUrl(): string {
  const configured = (import.meta.env.VITE_API_BASE_URL as string | undefined)?.trim();
  if (configured) {
    const clean = configured.replace(/\/+$/, '');
    if (import.meta.env.PROD && !clean.startsWith('https://')) {
      throw new Error('Production VITE_API_BASE_URL must use HTTPS.');
    }
    return clean;
  }
  return '/api/v1';
}

export const API_BASE_URL = resolveBaseUrl();

export class ApiClientError extends Error {
  constructor(
    public readonly status: number,
    public readonly code: string,
    message: string,
    public readonly fields?: Array<{ path: string; message: string }>,
  ) {
    super(message);
  }
}

export function getStoredToken(): string | null {
  localStorage.removeItem(TOKEN_KEY);
  return sessionStorage.getItem(TOKEN_KEY);
}

export function setStoredToken(token: string | null) {
  localStorage.removeItem(TOKEN_KEY);
  if (token) {
    sessionStorage.setItem(TOKEN_KEY, token);
  } else {
    sessionStorage.removeItem(TOKEN_KEY);
  }
}

let unauthorizedHandler: (() => void) | null = null;
export function onUnauthorized(handler: () => void) {
  unauthorizedHandler = handler;
}

async function request<T>(
  method: string,
  path: string,
  options: {
    body?: unknown;
    headers?: Record<string, string>;
    tokenOverride?: string;
    skipAuthRedirect?: boolean;
  } = {},
): Promise<T> {
  const token = options.tokenOverride ?? getStoredToken();
  const headers: Record<string, string> = {
    ...(options.headers ?? {}),
  };
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  let body: BodyInit | undefined;
  if (options.body instanceof FormData) {
    body = options.body;
  } else if (options.body !== undefined) {
    headers['Content-Type'] = 'application/json';
    body = JSON.stringify(options.body);
  }

  const res = await fetch(`${API_BASE_URL}${path}`, {
    method,
    headers,
    body,
  });

  if (res.status === 401 && !options.skipAuthRedirect) {
    setStoredToken(null);
    unauthorizedHandler?.();
  }

  const text = await res.text();
  let parsed: any = null;
  if (text) {
    try {
      parsed = JSON.parse(text);
    } catch {
      parsed = text;
    }
  }

  if (!res.ok) {
    const code = (parsed && typeof parsed === 'object' && parsed.code) || `HTTP_${res.status}`;
    const firstField =
      parsed && typeof parsed === 'object' && Array.isArray(parsed.fields) && parsed.fields[0]?.message;
    const message =
      firstField ||
      (parsed && typeof parsed === 'object' && parsed.message) ||
      `Lỗi máy chủ (${res.status}).`;
    throw new ApiClientError(
      res.status,
      String(code),
      String(message),
      Array.isArray(parsed?.fields) ? parsed.fields : undefined,
    );
  }

  return parsed as T;
}

function queryString(params: Record<string, string | number | boolean | undefined | null>): string {
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v !== undefined && v !== null && String(v).trim() !== '') {
      sp.set(k, String(v));
    }
  }
  const s = sp.toString();
  return s ? `?${s}` : '';
}

export async function fetchAuthorizedBlob(path: string): Promise<{ blob: Blob; contentType: string }> {
  const token = getStoredToken();
  const res = await fetch(`${API_BASE_URL}${path}`, {
    headers: token ? { Authorization: `Bearer ${token}` } : {},
  });
  if (res.status === 401) {
    setStoredToken(null);
    unauthorizedHandler?.();
  }
  if (!res.ok) {
    throw new ApiClientError(res.status, `HTTP_${res.status}`, 'Không thể tải tệp từ máy chủ.');
  }
  return {
    blob: await res.blob(),
    contentType: res.headers.get('content-type') || 'application/octet-stream',
  };
}

export const adminApi = {
  async login(identifier: string, password: string) {
    return request<{ token: string; expiresAt: string; account: Actor }>('POST', '/auth/login', {
      body: { identifier, password },
      skipAuthRedirect: true,
    });
  },
  async logout(tokenOverride?: string) {
    return request<{ signedOut: boolean }>('DELETE', '/auth/session', {
      tokenOverride,
      skipAuthRedirect: true,
    });
  },
  async me() {
    return request<Actor>('GET', '/auth/me');
  },
  async changePassword(currentPassword: string, newPassword: string) {
    return request<{ updated: boolean }>('PUT', '/auth/password', {
      body: { currentPassword, newPassword },
      skipAuthRedirect: true,
    });
  },
  async dashboard() {
    return request<AdminDashboardData>('GET', '/admin/dashboard');
  },
  async statistics(days: number | null) {
    return request<AdminStatisticsData>(
      'GET',
      `/admin/statistics${queryString({ days: days ?? undefined })}`,
    );
  },
  async exportReport(params: {
    format: 'csv' | 'json';
    days?: number | null;
    status?: string;
    urgency?: string;
    emergencyOnly?: boolean;
  }) {
    const qs = queryString({
      format: params.format,
      days: params.days ?? undefined,
      status: params.status || undefined,
      urgency: params.urgency || undefined,
      emergencyOnly: params.emergencyOnly ? '1' : undefined,
    });
    const { blob } = await fetchAuthorizedBlob(`/admin/reports/export${qs}`);
    const dateTag = new Date().toISOString().slice(0, 10);
    const filename = `bao-cao-cuu-tro-${dateTag}.${params.format}`;
    const url = URL.createObjectURL(blob);
    try {
      const link = document.createElement('a');
      link.href = url;
      link.download = filename;
      document.body.appendChild(link);
      link.click();
      link.remove();
    } finally {
      URL.revokeObjectURL(url);
    }
  },
  async listRequests(before?: string) {
    return request<PagedResponse<RequestSummary>>(
      'GET',
      `/requests${queryString({ before, limit: PAGE_SIZE })}`,
    );
  },
  async getRequest(id: string) {
    return request<RequestDetail>('GET', `/requests/${id}`);
  },
  async requestSimilar(id: string) {
    return request<{ criteria: string; items: SimilarCandidate[] }>('GET', `/requests/${id}/similar`);
  },
  async requestHistory(id: string, before?: string) {
    return request<PagedResponse<RequestDetail['history'][number]>>(
      'GET',
      `/requests/${id}/history${queryString({ before, limit: PAGE_SIZE })}`,
    );
  },
  async requestReports(id: string, before?: string) {
    return request<PagedResponse<RequestDetail['reports'][number]>>(
      'GET',
      `/requests/${id}/reports${queryString({ before, limit: PAGE_SIZE })}`,
    );
  },
  async reviewRequest(
    id: string,
    revision: number,
    decision: 'valid' | 'needs_info' | 'invalid',
    reason: string,
  ) {
    return request('POST', `/requests/${id}/reviews`, {
      headers: { 'If-Match': `"${revision}"` },
      body: {
        operationId: crypto.randomUUID(),
        decision,
        reason,
      },
    });
  },
  async mapOverview(params: { severity?: string; type?: string; urgency?: string; province?: string }) {
    return request<MapOverviewData>('GET', `/map/overview${queryString(params)}`);
  },
  async listHazards(params: { includeInactive?: boolean; province?: string; before?: string }) {
    return request<PagedResponse<HazardZone>>(
      'GET',
      `/map/hazards${queryString({
        includeInactive: params.includeInactive ? '1' : undefined,
        province: params.province,
        before: params.before,
        limit: PAGE_SIZE,
      })}`,
    );
  },
  async createHazard(payload: {
    kind: 'flood_zone' | 'road_blocked';
    severity: 'light' | 'severe' | 'danger';
    title: string;
    description: string;
    province: string;
    latitude: number;
    longitude: number;
    radiusMetres: number;
    evidenceIds?: string[];
  }) {
    return request<HazardZone>('POST', '/map/hazards', { body: payload });
  },
  async updateHazard(
    id: string,
    payload: Partial<Pick<HazardZone, 'severity' | 'title' | 'description' | 'radiusMetres' | 'active'>>,
  ) {
    return request<HazardZone>('PUT', `/map/hazards/${id}`, { body: payload });
  },
  async deactivateHazard(id: string) {
    return request<HazardZone>('DELETE', `/map/hazards/${id}`);
  },
  async uploadHazardEvidence(file: File): Promise<{ id: string }> {
    const fd = new FormData();
    fd.append(
      'metadata',
      JSON.stringify({
        operationId: crypto.randomUUID(),
        kind: 'hazard',
        capturedAt: new Date().toISOString(),
      }),
    );
    fd.append('image', file);
    return request<{ id: string }>('POST', '/evidence', { body: fd });
  },
  async listTeams(params: { status?: string; province?: string; search?: string; before?: string }) {
    return request<PagedResponse<RescueTeamSummary>>(
      'GET',
      `/admin/teams${queryString({
        status: params.status || undefined,
        province: params.province || undefined,
        search: params.search || undefined,
        before: params.before,
        limit: PAGE_SIZE,
      })}`,
    );
  },
  async getTeam(id: string) {
    return request<RescueTeamSummary>('GET', `/admin/teams/${id}`);
  },
  async reviewTeam(id: string, decision: 'approved' | 'rejected' | 'suspended', reason: string) {
    return request<RescueTeamSummary>('POST', `/admin/teams/${id}/review`, {
      body: { decision, reason },
    });
  },
  async listAccounts(params: { search?: string; role?: string; before?: string }) {
    return request<PagedResponse<ManagedAccount>>(
      'GET',
      `/admin/accounts${queryString({
        search: params.search || undefined,
        role: params.role || undefined,
        before: params.before,
        limit: PAGE_SIZE,
      })}`,
    );
  },
  async provisionAccount(payload: {
    role: 'admin' | 'rescue' | 'citizen';
    displayName: string;
    phone?: string;
    email?: string;
    password: string;
    permissions?: string[];
    reason?: string;
    team?: {
      teamName?: string;
      leaderName?: string;
      leaderIdNumber?: string;
      contactPhone?: string;
      province: string;
      communes?: string[];
      memberCount?: number;
      vehicles?: string;
      supplies?: string;
      capabilities?: string;
      approved?: boolean;
    };
  }) {
    return request<ManagedAccount>('POST', '/admin/accounts', { body: payload });
  },
  async lockAccount(id: string, reason: string) {
    return request<{ id: string; locked: boolean }>('POST', `/admin/accounts/${id}/lock`, {
      body: { reason },
    });
  },
  async unlockAccount(id: string, reason = 'Mở khóa tài khoản bởi quản trị viên') {
    return request<{ id: string; locked: boolean }>('POST', `/admin/accounts/${id}/unlock`, {
      body: { reason },
    });
  },
  async updateAccountPermissions(id: string, permissions: string[], reason = '') {
    return request<{ id: string; permissions: string[] }>('PUT', `/admin/accounts/${id}/permissions`, {
      body: { permissions, reason },
    });
  },
  async getCatalogs() {
    return request<{ reliefTypes: string[]; urgencyLevels: string[]; provinces: string[] }>('GET', '/catalogs');
  },
  async updateCatalogs(reliefTypes: string[], urgencyLevels: string[]) {
    return request<{ reliefTypes: string[]; urgencyLevels: string[] }>('PUT', '/admin/catalogs', {
      body: { reliefTypes, urgencyLevels },
    });
  },
  async getOtpLimits() {
    return request<OtpLimits>('GET', '/admin/settings/otp-limits');
  },
  async updateOtpLimits(limits: OtpLimits) {
    return request<OtpLimits>('PUT', '/admin/settings/otp-limits', { body: limits });
  },
  async getSmsSettings() {
    return request<SmsSettings>('GET', '/admin/sms/settings');
  },
  async updateSmsSettings(settings: SmsSettingsUpdateInput) {
    return request<SmsSettings>('PUT', '/admin/sms/settings', { body: settings });
  },
  async sendTestSms(phone: string, message?: string) {
    return request<{ sent: boolean; phone: string }>('POST', '/admin/sms/test', {
      body: message?.trim() ? { phone, message: message.trim() } : { phone },
    });
  },
  async listSmsQueue(params: { status?: string; before?: string }) {
    return request<PagedResponse<SmsQueueItem>>(
      'GET',
      `/admin/sms/queue${queryString({
        status: params.status || 'all',
        before: params.before,
        limit: PAGE_SIZE,
      })}`,
    );
  },
  async resolveSmsQueue(id: string, decision: 'dismiss' | 'create_request', address?: string) {
    return request('POST', `/admin/sms/queue/${id}/resolve`, {
      body: decision === 'create_request' ? { decision, address } : { decision },
    });
  },
  async listOfflineConflicts(params: { status?: string; before?: string }) {
    return request<PagedResponse<OfflineConflictItem>>(
      'GET',
      `/admin/offline-conflicts${queryString({
        status: params.status || 'all',
        before: params.before,
        limit: PAGE_SIZE,
      })}`,
    );
  },
  async resolveOfflineConflict(id: string, note: string) {
    return request('POST', `/admin/offline-conflicts/${id}/resolve`, {
      body: { note },
    });
  },
  async listAudit(params: { action?: string; before?: string }) {
    return request<PagedResponse<UnifiedAuditItem>>(
      'GET',
      `/admin/audit${queryString({
        action: params.action || undefined,
        before: params.before,
        limit: PAGE_SIZE,
      })}`,
    );
  },
};
