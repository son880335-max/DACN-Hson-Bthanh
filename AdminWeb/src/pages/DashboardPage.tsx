import { useCallback, useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { AlertTriangle, CheckCircle2, Clock, RefreshCw, ShieldAlert, Ship, Users } from 'lucide-react';
import { StatusBadge, stageTone, verificationTone } from '../components/StatusBadge';
import { adminApi, ApiClientError } from '../lib/api';
import { formatDateTime, STAGE_LABELS, VERIFICATION_LABELS } from '../lib/vietnam';
import type { AdminDashboardData } from '../types/api';

export function DashboardPage() {
  const navigate = useNavigate();
  const [data, setData] = useState<AdminDashboardData | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await adminApi.dashboard();
      setData(res);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Chưa tải được dữ liệu tổng quan.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  const t = data?.totals;

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-slate-900">Tổng quan Điều phối Cứu trợ</h1>
          <p className="text-sm text-slate-500">
            Cập nhật trực tiếp từ cơ sở dữ liệu hệ thống {data ? `• ${formatDateTime(data.generatedAt)}` : ''}
          </p>
        </div>
        <button
          type="button"
          onClick={load}
          disabled={loading}
          className="inline-flex items-center gap-2 rounded-xl border border-slate-200 bg-white px-4 py-2 text-sm font-medium text-slate-700 shadow-xs hover:bg-slate-50 disabled:opacity-50"
        >
          <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
          Tải lại
        </button>
      </div>

      {error && (
        <div className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>
      )}

      {t && (
        <>
          <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
            <div className="rounded-2xl border border-red-200 bg-white p-5 shadow-xs">
              <div className="flex items-center justify-between text-red-700">
                <span className="text-xs font-bold uppercase tracking-wider">Đang chờ nhận</span>
                <AlertTriangle className="h-5 w-5" />
              </div>
              <div className="mt-2 text-3xl font-extrabold text-slate-900">{t.waiting}</div>
              <div className="mt-1 text-xs text-slate-600">
                SOS khẩn cấp: <strong className="text-red-700">{t.emergencyOpen}</strong> • Chờ xác minh: {t.pendingVerification}
              </div>
            </div>

            <div className="rounded-2xl border border-teal-200 bg-white p-5 shadow-xs">
              <div className="flex items-center justify-between text-teal-700">
                <span className="text-xs font-bold uppercase tracking-wider">Đang cứu hộ</span>
                <Ship className="h-5 w-5" />
              </div>
              <div className="mt-2 text-3xl font-extrabold text-slate-900">{t.active}</div>
              <div className="mt-1 text-xs text-slate-600">
                Đã nhận: {t.accepted} • Đang đi: {t.travelling} • Đến nơi: {t.arrived}
              </div>
            </div>

            <div className="rounded-2xl border border-emerald-200 bg-white p-5 shadow-xs">
              <div className="flex items-center justify-between text-emerald-700">
                <span className="text-xs font-bold uppercase tracking-wider">Đã hoàn thành</span>
                <CheckCircle2 className="h-5 w-5" />
              </div>
              <div className="mt-2 text-3xl font-extrabold text-slate-900">{t.completed}</div>
              <div className="mt-1 text-xs text-slate-600">
                Tổng yêu cầu: {t.totalRequests} • Hủy: {t.cancelled} • Không hợp lệ: {t.invalid}
              </div>
            </div>

            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
              <div className="flex items-center justify-between text-slate-700">
                <span className="text-xs font-bold uppercase tracking-wider">Đội cứu hộ</span>
                <Users className="h-5 w-5 text-teal-700" />
              </div>
              <div className="mt-2 text-3xl font-extrabold text-slate-900">{t.approvedTeams}</div>
              <div className="mt-1 text-xs text-slate-600">
                Đang chờ duyệt:{' '}
                <Link to="/teams" className="font-semibold text-amber-700 underline">
                  {t.pendingTeams} hồ sơ
                </Link>
              </div>
            </div>
          </div>

          <div className="grid gap-6 lg:grid-cols-2">
            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
              <h2 className="text-base font-bold text-slate-900">Theo mức độ khẩn cấp</h2>
              <div className="mt-4 space-y-3">
                {data.byUrgency.length === 0 ? (
                  <p className="text-sm text-slate-400">Chưa có dữ liệu.</p>
                ) : (
                  data.byUrgency.map(item => (
                    <div key={item.urgency} className="flex items-center justify-between rounded-xl bg-slate-50 px-3.5 py-2.5 text-sm">
                      <span className="font-semibold text-slate-800">{item.urgency}</span>
                      <span className="text-slate-600">
                        Đang mở: <strong className="text-teal-800">{item.openCount}</strong> / Tổng: {item.total}
                      </span>
                    </div>
                  ))
                )}
              </div>
            </div>

            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
              <h2 className="text-base font-bold text-slate-900">Top khu vực có nhu cầu cao</h2>
              <div className="mt-4 max-h-64 space-y-2 overflow-y-auto pr-1">
                {data.byArea.length === 0 ? (
                  <p className="text-sm text-slate-400">Chưa có dữ liệu.</p>
                ) : (
                  data.byArea.map(area => (
                    <div key={area.area} className="flex items-center justify-between border-b border-slate-100 pb-2 text-sm last:border-0">
                      <span className="truncate pr-3 font-medium text-slate-800">{area.area}</span>
                      <span className="shrink-0 text-xs text-slate-600">
                        Mở: <strong className="text-amber-700">{area.openCount}</strong> • Xong: {area.completedCount}
                      </span>
                    </div>
                  ))
                )}
              </div>
            </div>
          </div>

          <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
            <div className="flex items-center justify-between">
              <h2 className="flex items-center gap-2 text-base font-bold text-slate-900">
                <Clock className="h-4 w-4 text-red-600" />
                Ưu tiên điều phối ({data.priorityQueue.length})
              </h2>
              <Link to="/requests" className="text-sm font-semibold text-teal-700 hover:underline">
                Xem toàn bộ (50/trang) →
              </Link>
            </div>
            <div className="mt-4 overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead>
                  <tr className="border-b border-slate-200 text-xs uppercase text-slate-500">
                    <th className="py-2 pr-3">Mức độ</th>
                    <th className="py-2 pr-3">Khu vực / Địa chỉ</th>
                    <th className="py-2 pr-3">Nhu cầu</th>
                    <th className="py-2 pr-3">Trạng thái</th>
                    <th className="py-2 pr-3">Đội phụ trách</th>
                    <th className="py-2">Tạo lúc</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {data.priorityQueue.length === 0 ? (
                    <tr>
                      <td colSpan={6} className="py-6 text-center text-slate-400">
                        Hiện không có yêu cầu mở cần điều phối.
                      </td>
                    </tr>
                  ) : (
                    data.priorityQueue.map(item => (
                      <tr
                        key={item.id}
                        onClick={() => navigate(`/requests?id=${item.id}`)}
                        className="cursor-pointer transition hover:bg-slate-50"
                      >
                        <td className="py-2.5 pr-3">
                          <div className="flex items-center gap-1.5">
                            {item.isEmergency && (
                              <span className="inline-flex items-center gap-1 rounded bg-red-600 px-1.5 py-0.5 text-[11px] font-bold text-white">
                                <ShieldAlert className="h-3 w-3" /> SOS
                              </span>
                            )}
                            <span className="font-medium text-slate-800">{item.urgency}</span>
                          </div>
                        </td>
                        <td className="max-w-xs truncate py-2.5 pr-3 font-medium text-slate-900">{item.region}</td>
                        <td className="py-2.5 pr-3 text-slate-600">
                          {item.people} người • {item.types.join(', ')}
                        </td>
                        <td className="py-2.5 pr-3">
                          <div className="flex flex-wrap gap-1">
                            <StatusBadge label={STAGE_LABELS[item.status] ?? item.status} tone={stageTone(item.status)} />
                            <StatusBadge
                              label={VERIFICATION_LABELS[item.verification] ?? item.verification}
                              tone={verificationTone(item.verification)}
                            />
                          </div>
                        </td>
                        <td className="py-2.5 pr-3 text-slate-600">{item.teamName || 'Chưa nhận'}</td>
                        <td className="whitespace-nowrap py-2.5 text-xs text-slate-500">{formatDateTime(item.createdAt)}</td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </div>
        </>
      )}
    </div>
  );
}
