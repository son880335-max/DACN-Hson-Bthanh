import { useCallback, useEffect, useState } from 'react';
import { BarChart3, Download, RefreshCw } from 'lucide-react';
import { useAuth } from '../components/AuthProvider';
import { adminApi, ApiClientError } from '../lib/api';
import type { AdminStatisticsData } from '../types/api';

export function StatisticsPage() {
  const { hasPermission } = useAuth();
  const canExport = hasPermission('reports:export');

  const [days, setDays] = useState<number | null>(30);
  const [data, setData] = useState<AdminStatisticsData | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [exportStatus, setExportStatus] = useState('');
  const [emergencyOnly, setEmergencyOnly] = useState(false);
  const [exporting, setExporting] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const res = await adminApi.statistics(days);
      setData(res);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tải được số liệu thống kê.');
    } finally {
      setLoading(false);
    }
  }, [days]);

  useEffect(() => {
    void load();
  }, [load]);

  async function handleExport(format: 'csv' | 'json') {
    setExporting(true);
    setError(null);
    try {
      await adminApi.exportReport({
        format,
        days,
        status: exportStatus || undefined,
        emergencyOnly,
      });
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Xuất báo cáo thất bại.');
    } finally {
      setExporting(false);
    }
  }

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-slate-900">Thống kê & Xuất báo cáo</h1>
          <p className="text-sm text-slate-500">Tổng hợp hiệu quả cứu trợ, thời gian xử lý trung bình và kết xuất dữ liệu Excel (CSV UTF-8) / JSON.</p>
        </div>
        <div className="flex flex-wrap gap-1.5">
          {[
            { v: 7, label: '7 ngày' },
            { v: 30, label: '30 ngày' },
            { v: 90, label: '90 ngày' },
            { v: 365, label: '365 ngày' },
            { v: null, label: 'Tất cả' },
          ].map(opt => (
            <button
              key={String(opt.v)}
              type="button"
              onClick={() => setDays(opt.v)}
              className={`rounded-xl px-3 py-1.5 text-xs font-semibold ${
                days === opt.v ? 'bg-teal-700 text-white' : 'border border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
              }`}
            >
              {opt.label}
            </button>
          ))}
          <button
            type="button"
            onClick={load}
            className="inline-flex items-center gap-1 rounded-xl border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700"
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
          </button>
        </div>
      </div>

      {error && <div className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}

      {data && (
        <>
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-xs">
              <div className="text-xs font-semibold text-slate-500">Tổng yêu cầu</div>
              <div className="mt-1 text-2xl font-extrabold text-slate-900">{data.totals.totalRequests}</div>
              <div className="mt-1 text-xs text-slate-500">
                Xong: {data.totals.completed} • Đang mở: {data.totals.incomplete} • Hủy: {data.totals.cancelled}
              </div>
            </div>
            <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-xs">
              <div className="text-xs font-semibold text-slate-500">Số người cần / đã tiếp cận</div>
              <div className="mt-1 text-2xl font-extrabold text-teal-800">
                {data.totals.recordedPeopleReached} / {data.totals.requestedPeople}
              </div>
              <div className="mt-1 text-xs text-slate-500">Ghi nhận ở {data.totals.recordedPeopleCases} lượt hoàn thành</div>
            </div>
            <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-xs">
              <div className="text-xs font-semibold text-slate-500">Thời gian tiếp nhận TB</div>
              <div className="mt-1 text-2xl font-extrabold text-slate-900">
                {data.timings.avgAcceptMinutes !== null ? `${data.timings.avgAcceptMinutes} phút` : '—'}
              </div>
              <div className="mt-1 text-xs text-slate-500">Từ lúc gửi tới lúc có đội nhận</div>
            </div>
            <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-xs">
              <div className="text-xs font-semibold text-slate-500">Thời gian hoàn thành TB</div>
              <div className="mt-1 text-2xl font-extrabold text-slate-900">
                {data.timings.avgCompletionMinutes !== null ? `${data.timings.avgCompletionMinutes} phút` : '—'}
              </div>
              <div className="mt-1 text-xs text-slate-500">Người dân xác nhận: {data.totals.citizenConfirmedCount} ca</div>
            </div>
          </div>

          {canExport && (
            <div className="flex flex-wrap items-center justify-between gap-4 rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
              <div>
                <h2 className="flex items-center gap-2 text-base font-bold text-slate-900">
                  <BarChart3 className="h-5 w-5 text-teal-700" />
                  Xuất báo cáo cứu trợ
                </h2>
                <p className="text-xs text-slate-500">File CSV hỗ trợ UTF-8 BOM mở trực tiếp không lỗi font trên Microsoft Excel.</p>
              </div>
              <div className="flex flex-wrap items-center gap-3">
                <select
                  value={exportStatus}
                  onChange={e => setExportStatus(e.target.value)}
                  className="rounded-xl border border-slate-200 px-3 py-2 text-xs"
                >
                  <option value="">Tất cả trạng thái</option>
                  <option value="waiting">Đang chờ nhận</option>
                  <option value="accepted">Đang cứu hộ</option>
                  <option value="completed">Đã hoàn thành</option>
                  <option value="cancelled">Đã hủy</option>
                </select>
                <label className="flex items-center gap-1.5 text-xs font-medium text-slate-700">
                  <input
                    type="checkbox"
                    checked={emergencyOnly}
                    onChange={e => setEmergencyOnly(e.target.checked)}
                    className="h-4 w-4 rounded accent-red-600"
                  />
                  Chỉ xuất SOS Khẩn cấp
                </label>
                <button
                  type="button"
                  disabled={exporting}
                  onClick={() => void handleExport('csv')}
                  className="inline-flex items-center gap-1.5 rounded-xl bg-teal-700 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-800 disabled:opacity-50"
                >
                  <Download className="h-4 w-4" />
                  Tải CSV (Excel)
                </button>
                <button
                  type="button"
                  disabled={exporting}
                  onClick={() => void handleExport('json')}
                  className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50"
                >
                  <Download className="h-4 w-4" />
                  Tải JSON
                </button>
              </div>
            </div>
          )}

          <div className="grid gap-6 lg:grid-cols-2">
            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
              <h2 className="text-base font-bold text-slate-900">Phân bố theo loại nhu cầu</h2>
              <div className="mt-4 space-y-2.5">
                {data.byType.length === 0 ? (
                  <p className="text-sm text-slate-400">Chưa có dữ liệu.</p>
                ) : (
                  data.byType.map(item => (
                    <div key={item.type} className="flex items-center justify-between rounded-xl bg-slate-50 px-3.5 py-2 text-sm">
                      <span className="font-medium text-slate-800">{item.type}</span>
                      <span className="font-bold text-teal-800">{item.total}</span>
                    </div>
                  ))
                )}
              </div>
            </div>

            <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-xs">
              <h2 className="text-base font-bold text-slate-900">Phân bố theo khu vực</h2>
              <div className="mt-4 space-y-2.5">
                {data.byArea.length === 0 ? (
                  <p className="text-sm text-slate-400">Chưa có dữ liệu.</p>
                ) : (
                  data.byArea.map(area => (
                    <div key={area.area} className="flex items-center justify-between border-b border-slate-100 pb-2 text-sm last:border-0">
                      <span className="font-medium text-slate-800">{area.area}</span>
                      <span className="text-xs text-slate-600">
                        Tổng: <strong>{area.total}</strong> • Xong: {area.completed} • Chờ: {area.pending}
                      </span>
                    </div>
                  ))
                )}
              </div>
            </div>
          </div>
        </>
      )}
    </div>
  );
}
