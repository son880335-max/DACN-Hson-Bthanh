import { useCallback, useEffect, useState } from 'react';
import { Check, FileWarning, Plus, RefreshCw, Save, Trash2 } from 'lucide-react';
import { useAuth } from '../components/AuthProvider';
import { PaginationBar } from '../components/PaginationBar';
import { StatusBadge } from '../components/StatusBadge';
import { adminApi, ApiClientError } from '../lib/api';
import { formatDateTime } from '../lib/vietnam';
import type { OfflineConflictItem, OtpLimits, SmsQueueItem, SmsSettings, UnifiedAuditItem } from '../types/api';

export function SettingsPage() {
  const { hasPermission } = useAuth();
  const canSettings = hasPermission('settings:manage');
  const canAudit = hasPermission('audit:read');
  const canReview = hasPermission('requests:review');

  const [tab, setTab] = useState<'config' | 'sms' | 'conflicts' | 'audit'>(
    canSettings ? 'config' : canReview ? 'sms' : 'audit',
  );
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Config tab state
  const [reliefTypes, setReliefTypes] = useState<string[]>([]);
  const [urgencyLevels, setUrgencyLevels] = useState<string[]>([]);
  const [newType, setNewType] = useState('');
  const [newUrgency, setNewUrgency] = useState('');
  const [otp, setOtp] = useState<OtpLimits>({
    maxSendsPerHour: 5,
    maxSendsPerDay: 15,
    resendCooldownSeconds: 60,
    ttlMinutes: 5,
    maxVerifyAttempts: 5,
  });
  const [smsSettings, setSmsSettings] = useState<SmsSettings>({
    maxPerHour: 3,
    maxPerDay: 10,
    requirePin: true,
    gatewayPhone: '',
    webhookEnabled: true,
  });
  const [savingConfig, setSavingConfig] = useState(false);

  // SMS Queue paginated 50
  const [smsQueue, setSmsQueue] = useState<SmsQueueItem[]>([]);
  const [smsTotal, setSmsTotal] = useState<number | null>(null);
  const [smsStack, setSmsStack] = useState<(string | undefined)[]>([undefined]);
  const [smsNext, setSmsNext] = useState<string | null>(null);
  const [smsLoading, setSmsLoading] = useState(false);

  // Offline Conflicts paginated 50
  const [conflicts, setConflicts] = useState<OfflineConflictItem[]>([]);
  const [conflictsTotal, setConflictsTotal] = useState<number | null>(null);
  const [conflictsStack, setConflictsStack] = useState<(string | undefined)[]>([undefined]);
  const [conflictsNext, setConflictsNext] = useState<string | null>(null);
  const [conflictsLoading, setConflictsLoading] = useState(false);

  // Unified Audit paginated 50
  const [audit, setAudit] = useState<UnifiedAuditItem[]>([]);
  const [auditStack, setAuditStack] = useState<(string | undefined)[]>([undefined]);
  const [auditNext, setAuditNext] = useState<string | null>(null);
  const [auditActionFilter, setAuditActionFilter] = useState('');
  const [auditLoading, setAuditLoading] = useState(false);

  const loadConfig = useCallback(async () => {
    if (!canSettings) return;
    try {
      const [cat, otpRes, smsRes] = await Promise.all([
        adminApi.getCatalogs(),
        adminApi.getOtpLimits(),
        adminApi.getSmsSettings(),
      ]);
      setReliefTypes(cat.reliefTypes);
      setUrgencyLevels(cat.urgencyLevels);
      setOtp(otpRes);
      setSmsSettings(smsRes);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Chưa tải được cấu hình hệ thống.');
    }
  }, [canSettings]);

  const loadSmsQueue = useCallback(async (before?: string, stack?: (string | undefined)[]) => {
    setSmsLoading(true);
    try {
      const res = await adminApi.listSmsQueue({ status: 'all', before });
      setSmsQueue(res.items);
      setSmsNext(res.nextCursor);
      setSmsTotal(res.total ?? null);
      if (stack) setSmsStack(stack);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tải được hàng đợi SMS.');
    } finally {
      setSmsLoading(false);
    }
  }, []);

  const loadConflicts = useCallback(async (before?: string, stack?: (string | undefined)[]) => {
    setConflictsLoading(true);
    try {
      const res = await adminApi.listOfflineConflicts({ status: 'all', before });
      setConflicts(res.items);
      setConflictsNext(res.nextCursor);
      setConflictsTotal(res.total ?? null);
      if (stack) setConflictsStack(stack);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tải được xung đột ngoại tuyến.');
    } finally {
      setConflictsLoading(false);
    }
  }, []);

  const loadAudit = useCallback(
    async (before?: string, stack?: (string | undefined)[]) => {
      if (!canAudit) return;
      setAuditLoading(true);
      try {
        const res = await adminApi.listAudit({ action: auditActionFilter || undefined, before });
        setAudit(res.items);
        setAuditNext(res.nextCursor);
        if (stack) setAuditStack(stack);
      } catch (err) {
        setError(err instanceof ApiClientError ? err.message : 'Không tải được nhật ký kiểm toán.');
      } finally {
        setAuditLoading(false);
      }
    },
    [canAudit, auditActionFilter],
  );

  useEffect(() => {
    if (tab === 'config') void loadConfig();
    if (tab === 'sms') void loadSmsQueue(undefined, [undefined]);
    if (tab === 'conflicts') void loadConflicts(undefined, [undefined]);
    if (tab === 'audit') void loadAudit(undefined, [undefined]);
  }, [tab, loadConfig, loadSmsQueue, loadConflicts, loadAudit]);

  async function saveAllConfig() {
    setSavingConfig(true);
    setError(null);
    setNotice(null);
    try {
      await Promise.all([
        adminApi.updateCatalogs(reliefTypes, urgencyLevels),
        adminApi.updateOtpLimits(otp),
        adminApi.updateSmsSettings(smsSettings),
      ]);
      setNotice('Đã lưu danh mục, giới hạn OTP và cấu hình SMS.');
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Lưu cấu hình thất bại.');
    } finally {
      setSavingConfig(false);
    }
  }

  return (
    <div className="space-y-4">
      <div>
        <h1 className="text-2xl font-bold text-slate-900">Cấu hình Hệ thống & Nhật ký</h1>
        <p className="text-sm text-slate-500">Quản trị danh mục cứu trợ, OTP/SMS, xử lý hàng đợi lỗi và audit log (50 mục/trang).</p>
      </div>

      <div className="flex flex-wrap gap-2 border-b border-slate-200 pb-2">
        {canSettings && (
          <button
            type="button"
            onClick={() => setTab('config')}
            className={`rounded-xl px-4 py-2 text-xs font-semibold ${tab === 'config' ? 'bg-teal-700 text-white' : 'bg-white text-slate-700 hover:bg-slate-100'}`}
          >
            Danh mục • OTP • SMS
          </button>
        )}
        <button
          type="button"
          onClick={() => setTab('sms')}
          className={`rounded-xl px-4 py-2 text-xs font-semibold ${tab === 'sms' ? 'bg-teal-700 text-white' : 'bg-white text-slate-700 hover:bg-slate-100'}`}
        >
          Hàng đợi SMS
        </button>
        <button
          type="button"
          onClick={() => setTab('conflicts')}
          className={`rounded-xl px-4 py-2 text-xs font-semibold ${tab === 'conflicts' ? 'bg-teal-700 text-white' : 'bg-white text-slate-700 hover:bg-slate-100'}`}
        >
          Xung đột Ngoại tuyến
        </button>
        {canAudit && (
          <button
            type="button"
            onClick={() => setTab('audit')}
            className={`rounded-xl px-4 py-2 text-xs font-semibold ${tab === 'audit' ? 'bg-teal-700 text-white' : 'bg-white text-slate-700 hover:bg-slate-100'}`}
          >
            Nhật ký Audit
          </button>
        )}
      </div>

      {error && <div className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}
      {notice && <div className="rounded-xl bg-emerald-50 px-4 py-3 text-sm text-emerald-800">{notice}</div>}

      {tab === 'config' && canSettings && (
        <div className="space-y-6">
          <div className="grid gap-6 lg:grid-cols-2">
            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs space-y-4">
              <h2 className="text-base font-bold text-slate-900">Danh mục cứu trợ & Mức khẩn cấp</h2>
              <div>
                <div className="mb-1.5 text-xs font-semibold text-slate-600">Loại hỗ trợ</div>
                <div className="flex flex-wrap gap-1.5">
                  {reliefTypes.map(item => (
                    <span key={item} className="inline-flex items-center gap-1 rounded-lg bg-teal-50 px-2.5 py-1 text-xs font-medium text-teal-900">
                      {item}
                      <button
                        type="button"
                        onClick={() => setReliefTypes(prev => prev.filter(x => x !== item))}
                        className="text-teal-600 hover:text-red-600"
                      >
                        <Trash2 className="h-3 w-3" />
                      </button>
                    </span>
                  ))}
                </div>
                <div className="mt-2 flex gap-2">
                  <input
                    type="text"
                    placeholder="Thêm loại hỗ trợ..."
                    value={newType}
                    onChange={e => setNewType(e.target.value)}
                    className="flex-1 rounded-xl border border-slate-200 px-3 py-1.5 text-xs"
                  />
                  <button
                    type="button"
                    onClick={() => {
                      const v = newType.trim();
                      if (v && !reliefTypes.includes(v)) {
                        setReliefTypes(prev => [...prev, v]);
                        setNewType('');
                      }
                    }}
                    className="inline-flex items-center gap-1 rounded-xl bg-slate-900 px-3 py-1.5 text-xs font-semibold text-white"
                  >
                    <Plus className="h-3.5 w-3.5" /> Thêm
                  </button>
                </div>
              </div>

              <div>
                <div className="mb-1.5 text-xs font-semibold text-slate-600">Mức độ khẩn cấp</div>
                <div className="flex flex-wrap gap-1.5">
                  {urgencyLevels.map(item => (
                    <span key={item} className="inline-flex items-center gap-1 rounded-lg bg-amber-50 px-2.5 py-1 text-xs font-medium text-amber-900">
                      {item}
                      <button
                        type="button"
                        onClick={() => setUrgencyLevels(prev => prev.filter(x => x !== item))}
                        className="text-amber-600 hover:text-red-600"
                      >
                        <Trash2 className="h-3 w-3" />
                      </button>
                    </span>
                  ))}
                </div>
                <div className="mt-2 flex gap-2">
                  <input
                    type="text"
                    placeholder="Thêm mức khẩn cấp..."
                    value={newUrgency}
                    onChange={e => setNewUrgency(e.target.value)}
                    className="flex-1 rounded-xl border border-slate-200 px-3 py-1.5 text-xs"
                  />
                  <button
                    type="button"
                    onClick={() => {
                      const v = newUrgency.trim();
                      if (v && !urgencyLevels.includes(v)) {
                        setUrgencyLevels(prev => [...prev, v]);
                        setNewUrgency('');
                      }
                    }}
                    className="inline-flex items-center gap-1 rounded-xl bg-slate-900 px-3 py-1.5 text-xs font-semibold text-white"
                  >
                    <Plus className="h-3.5 w-3.5" /> Thêm
                  </button>
                </div>
              </div>
            </div>

            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs space-y-4">
              <h2 className="text-base font-bold text-slate-900">Giới hạn OTP & SMS Cứu trợ</h2>
              <div className="grid grid-cols-2 gap-3 text-xs">
                <label className="space-y-1">
                  <span className="font-semibold text-slate-600">OTP tối đa / giờ</span>
                  <input type="number" value={otp.maxSendsPerHour} onChange={e => setOtp({ ...otp, maxSendsPerHour: Number(e.target.value) })} className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
                <label className="space-y-1">
                  <span className="font-semibold text-slate-600">OTP tối đa / ngày</span>
                  <input type="number" value={otp.maxSendsPerDay} onChange={e => setOtp({ ...otp, maxSendsPerDay: Number(e.target.value) })} className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
                <label className="space-y-1">
                  <span className="font-semibold text-slate-600">Chờ gửi lại (giây)</span>
                  <input type="number" value={otp.resendCooldownSeconds} onChange={e => setOtp({ ...otp, resendCooldownSeconds: Number(e.target.value) })} className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
                <label className="space-y-1">
                  <span className="font-semibold text-slate-600">Hiệu lực OTP (phút)</span>
                  <input type="number" value={otp.ttlMinutes} onChange={e => setOtp({ ...otp, ttlMinutes: Number(e.target.value) })} className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
                <label className="space-y-1">
                  <span className="font-semibold text-slate-600">SMS tối đa / giờ</span>
                  <input type="number" value={smsSettings.maxPerHour} onChange={e => setSmsSettings({ ...smsSettings, maxPerHour: Number(e.target.value) })} className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
                <label className="space-y-1">
                  <span className="font-semibold text-slate-600">SMS tối đa / ngày</span>
                  <input type="number" value={smsSettings.maxPerDay} onChange={e => setSmsSettings({ ...smsSettings, maxPerDay: Number(e.target.value) })} className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
                <label className="col-span-2 space-y-1">
                  <span className="font-semibold text-slate-600">Số Gateway SMS dự phòng</span>
                  <input type="text" value={smsSettings.gatewayPhone} onChange={e => setSmsSettings({ ...smsSettings, gatewayPhone: e.target.value })} placeholder="+84..." className="w-full rounded-xl border border-slate-200 px-3 py-1.5 text-sm" />
                </label>
              </div>
              <div className="flex flex-wrap gap-4 text-xs font-medium text-slate-700">
                <label className="flex items-center gap-2">
                  <input type="checkbox" checked={smsSettings.requirePin} onChange={e => setSmsSettings({ ...smsSettings, requirePin: e.target.checked })} className="h-4 w-4 accent-teal-700" />
                  Bắt buộc PIN khi gửi SMS cứu trợ
                </label>
                <label className="flex items-center gap-2">
                  <input type="checkbox" checked={smsSettings.webhookEnabled} onChange={e => setSmsSettings({ ...smsSettings, webhookEnabled: e.target.checked })} className="h-4 w-4 accent-teal-700" />
                  Bật tiếp nhận Webhook SMS
                </label>
              </div>
            </div>
          </div>

          <button
            type="button"
            disabled={savingConfig}
            onClick={saveAllConfig}
            className="inline-flex items-center gap-2 rounded-xl bg-teal-700 px-5 py-2.5 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50"
          >
            <Save className="h-4 w-4" />
            {savingConfig ? 'Đang lưu cấu hình...' : 'Lưu tất cả cấu hình'}
          </button>
        </div>
      )}

      {tab === 'sms' && (
        <div>
          <div className="mb-3 flex justify-end">
            <button type="button" onClick={() => loadSmsQueue(smsStack[smsStack.length - 1])} className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium">
              <RefreshCw className={`h-3.5 w-3.5 ${smsLoading ? 'animate-spin' : ''}`} /> Làm mới
            </button>
          </div>
          <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
            <table className="w-full text-left text-sm">
              <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                <tr>
                  <th className="px-4 py-3">SĐT gửi</th>
                  <th className="px-4 py-3">Nội dung tin nhắn</th>
                  <th className="px-4 py-3">Trạng thái</th>
                  <th className="px-4 py-3">Thời gian</th>
                  {canReview && <th className="px-4 py-3 text-right">Xử lý</th>}
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {smsQueue.length === 0 ? (
                  <tr><td colSpan={canReview ? 5 : 4} className="px-4 py-8 text-center text-slate-400">Hàng đợi SMS trống.</td></tr>
                ) : (
                  smsQueue.map(s => (
                    <tr key={s.id}>
                      <td className="px-4 py-3 font-medium text-slate-900">{s.phone}</td>
                      <td className="px-4 py-3 text-xs text-slate-700">
                        <div>{s.body}</div>
                        {s.errorReason && <div className="mt-0.5 text-red-600">{s.errorReason}</div>}
                      </td>
                      <td className="px-4 py-3"><StatusBadge label={s.status} tone={s.status === 'resolved' ? 'emerald' : 'amber'} /></td>
                      <td className="whitespace-nowrap px-4 py-3 text-xs text-slate-500">{formatDateTime(s.createdAt)}</td>
                      {canReview && (
                        <td className="px-4 py-3 text-right">
                          {s.status !== 'resolved' && s.status !== 'processed' && (
                            <div className="inline-flex gap-1.5">
                              <button
                                type="button"
                                onClick={async () => {
                                  await adminApi.resolveSmsQueue(s.id, 'create_request', s.body);
                                  await loadSmsQueue(smsStack[smsStack.length - 1]);
                                }}
                                className="rounded-lg bg-teal-700 px-2.5 py-1 text-xs font-semibold text-white"
                              >
                                Tạo đơn
                              </button>
                              <button
                                type="button"
                                onClick={async () => {
                                  await adminApi.resolveSmsQueue(s.id, 'dismiss');
                                  await loadSmsQueue(smsStack[smsStack.length - 1]);
                                }}
                                className="rounded-lg bg-slate-100 px-2.5 py-1 text-xs font-semibold text-slate-700"
                              >
                                Bỏ qua
                              </button>
                            </div>
                          )}
                        </td>
                      )}
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <PaginationBar
            currentPage={smsStack.length}
            currentCount={smsQueue.length}
            totalCount={smsTotal}
            hasPrevious={smsStack.length > 1}
            hasNext={smsNext !== null}
            loading={smsLoading}
            onPrevious={() => {
              const prev = smsStack.slice(0, -1);
              void loadSmsQueue(prev[prev.length - 1], prev);
            }}
            onNext={() => {
              if (!smsNext) return;
              void loadSmsQueue(smsNext, [...smsStack, smsNext]);
            }}
          />
        </div>
      )}

      {tab === 'conflicts' && (
        <div>
          <div className="mb-3 flex justify-end">
            <button type="button" onClick={() => loadConflicts(conflictsStack[conflictsStack.length - 1])} className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium">
              <RefreshCw className={`h-3.5 w-3.5 ${conflictsLoading ? 'animate-spin' : ''}`} /> Làm mới
            </button>
          </div>
          <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
            <table className="w-full text-left text-sm">
              <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                <tr>
                  <th className="px-4 py-3">Đội cứu hộ</th>
                  <th className="px-4 py-3">Thao tác & Lý do xung đột</th>
                  <th className="px-4 py-3">Trạng thái</th>
                  <th className="px-4 py-3">Thời gian</th>
                  {canReview && <th className="px-4 py-3 text-right">Xử lý</th>}
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {conflicts.length === 0 ? (
                  <tr><td colSpan={canReview ? 5 : 4} className="px-4 py-8 text-center text-slate-400">Không có xung đột đồng bộ ngoại tuyến.</td></tr>
                ) : (
                  conflicts.map(c => (
                    <tr key={c.id}>
                      <td className="px-4 py-3 text-xs">
                        <div className="font-semibold text-slate-900">{c.rescuerName}</div>
                        <div className="text-slate-500">{c.rescuerPhone || '—'}</div>
                      </td>
                      <td className="px-4 py-3 text-xs">
                        <div className="font-semibold text-amber-800 flex items-center gap-1">
                          <FileWarning className="h-3.5 w-3.5" /> {c.action}
                        </div>
                        <div className="text-slate-600">{c.conflictReason}</div>
                      </td>
                      <td className="px-4 py-3">
                        <StatusBadge label={c.resolutionStatus === 'resolved' ? 'Đã đối soát' : 'Chưa xử lý'} tone={c.resolutionStatus === 'resolved' ? 'emerald' : 'amber'} />
                      </td>
                      <td className="whitespace-nowrap px-4 py-3 text-xs text-slate-500">{formatDateTime(c.createdAt)}</td>
                      {canReview && (
                        <td className="px-4 py-3 text-right">
                          {c.resolutionStatus !== 'resolved' && (
                            <button
                              type="button"
                              onClick={async () => {
                                await adminApi.resolveOfflineConflict(c.id, 'Đã đối soát trên Web Admin');
                                await loadConflicts(conflictsStack[conflictsStack.length - 1]);
                              }}
                              className="inline-flex items-center gap-1 rounded-lg bg-teal-700 px-3 py-1 text-xs font-semibold text-white"
                            >
                              <Check className="h-3.5 w-3.5" /> Đánh dấu đã đối soát
                            </button>
                          )}
                        </td>
                      )}
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <PaginationBar
            currentPage={conflictsStack.length}
            currentCount={conflicts.length}
            totalCount={conflictsTotal}
            hasPrevious={conflictsStack.length > 1}
            hasNext={conflictsNext !== null}
            loading={conflictsLoading}
            onPrevious={() => {
              const prev = conflictsStack.slice(0, -1);
              void loadConflicts(prev[prev.length - 1], prev);
            }}
            onNext={() => {
              if (!conflictsNext) return;
              void loadConflicts(conflictsNext, [...conflictsStack, conflictsNext]);
            }}
          />
        </div>
      )}

      {tab === 'audit' && canAudit && (
        <div>
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
            <select
              value={auditActionFilter}
              onChange={e => setAuditActionFilter(e.target.value)}
              className="rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs"
            >
              <option value="">Tất cả loại hành động</option>
              <option value="account.">Thao tác tài khoản</option>
              <option value="team.">Duyệt đội cứu hộ</option>
              <option value="dispatch.">Điều phối</option>
              <option value="reviewed">Xác minh yêu cầu</option>
              <option value="report.exported">Xuất báo cáo</option>
            </select>
            <button type="button" onClick={() => loadAudit(auditStack[auditStack.length - 1])} className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-3.5 py-2 text-xs font-medium">
              <RefreshCw className={`h-3.5 w-3.5 ${auditLoading ? 'animate-spin' : ''}`} /> Làm mới
            </button>
          </div>
          <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
            <table className="w-full text-left text-sm">
              <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                <tr>
                  <th className="px-4 py-3">Hành động</th>
                  <th className="px-4 py-3">Người thực hiện</th>
                  <th className="px-4 py-3">Đối tượng</th>
                  <th className="px-4 py-3">Chi tiết</th>
                  <th className="px-4 py-3">Thời gian</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {audit.length === 0 ? (
                  <tr><td colSpan={5} className="px-4 py-8 text-center text-slate-400">Chưa có bản ghi kiểm toán nào.</td></tr>
                ) : (
                  audit.map(a => (
                    <tr key={a.id} className="text-xs">
                      <td className="px-4 py-3 font-mono font-semibold text-teal-800">{a.action}</td>
                      <td className="px-4 py-3 font-medium text-slate-900">{a.actorName}</td>
                      <td className="px-4 py-3 text-slate-700">{a.targetName}</td>
                      <td className="px-4 py-3 text-slate-500">{a.reason || '—'}</td>
                      <td className="whitespace-nowrap px-4 py-3 text-slate-500">{formatDateTime(a.createdAt)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <PaginationBar
            currentPage={auditStack.length}
            currentCount={audit.length}
            hasPrevious={auditStack.length > 1}
            hasNext={auditNext !== null}
            loading={auditLoading}
            onPrevious={() => {
              const prev = auditStack.slice(0, -1);
              void loadAudit(prev[prev.length - 1], prev);
            }}
            onNext={() => {
              if (!auditNext) return;
              void loadAudit(auditNext, [...auditStack, auditNext]);
            }}
          />
        </div>
      )}
    </div>
  );
}
