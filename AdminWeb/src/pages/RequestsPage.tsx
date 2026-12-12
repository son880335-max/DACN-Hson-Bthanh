import { useCallback, useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { AlertCircle, Check, Copy, History, RefreshCw, Search, ShieldAlert, X } from 'lucide-react';
import { AuthImage } from '../components/AuthImage';
import { useAuth } from '../components/AuthProvider';
import { PaginationBar } from '../components/PaginationBar';
import { StatusBadge, stageTone, verificationTone } from '../components/StatusBadge';
import { adminApi, ApiClientError } from '../lib/api';
import { formatDateTime, STAGE_LABELS, VERIFICATION_LABELS } from '../lib/vietnam';
import type { RequestDetail, RequestSummary, SimilarCandidate } from '../types/api';

export function RequestsPage() {
  const { hasPermission } = useAuth();
  const [searchParams, setSearchParams] = useSearchParams();
  const [items, setItems] = useState<RequestSummary[]>([]);
  const [cursorStack, setCursorStack] = useState<(string | undefined)[]>([undefined]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [filterKey, setFilterKey] = useState<string>('all');
  const [search, setSearch] = useState('');

  const [selectedId, setSelectedId] = useState<string | null>(searchParams.get('id'));
  const [detail, setDetail] = useState<RequestDetail | null>(null);
  const [similar, setSimilar] = useState<SimilarCandidate[]>([]);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailTab, setDetailTab] = useState<'info' | 'history' | 'reports' | 'similar'>('info');

  const [historyItems, setHistoryItems] = useState<RequestDetail['history']>([]);
  const [historyStack, setHistoryStack] = useState<(string | undefined)[]>([undefined]);
  const [historyNext, setHistoryNext] = useState<string | null>(null);
  const [historyLoading, setHistoryLoading] = useState(false);

  const [reportItems, setReportItems] = useState<RequestDetail['reports']>([]);
  const [reportStack, setReportStack] = useState<(string | undefined)[]>([undefined]);
  const [reportNext, setReportNext] = useState<string | null>(null);
  const [reportLoading, setReportLoading] = useState(false);

  const [reviewDecision, setReviewDecision] = useState<'valid' | 'needs_info' | 'invalid'>('valid');
  const [reviewReason, setReviewReason] = useState('');
  const [reviewSubmitting, setReviewSubmitting] = useState(false);
  const [actionFeedback, setActionFeedback] = useState<string | null>(null);

  const currentPage = cursorStack.length;

  const loadPage = useCallback(async (before?: string, stackOverride?: (string | undefined)[]) => {
    setLoading(true);
    setError(null);
    try {
      const res = await adminApi.listRequests(before);
      setItems(res.items);
      setNextCursor(res.nextCursor);
      if (stackOverride) setCursorStack(stackOverride);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Chưa tải được danh sách yêu cầu.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadPage(undefined, [undefined]);
  }, [loadPage]);

  const loadDetail = useCallback(async (id: string) => {
    setDetailLoading(true);
    setActionFeedback(null);
    setDetailTab('info');
    try {
      const d = await adminApi.getRequest(id);
      setDetail(d);
      setHistoryItems(d.history);
      setHistoryStack([undefined]);
      setHistoryNext(d.historyNextCursor);
      setReportItems(d.reports);
      setReportStack([undefined]);
      setReportNext(d.reportsNextCursor);
      setReviewReason('');
      setReviewDecision('valid');
      setSimilar([]);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tải được chi tiết yêu cầu.');
    } finally {
      setDetailLoading(false);
    }
  }, []);

  useEffect(() => {
    if (selectedId) {
      void loadDetail(selectedId);
    }
  }, [selectedId, loadDetail]);

  const loadSimilar = async () => {
    if (!detail) return;
    try {
      const res = await adminApi.requestSimilar(detail.id);
      setSimilar(res.items);
    } catch {
      setSimilar([]);
    }
  };

  const loadHistoryPage = async (before?: string, nextStack?: (string | undefined)[]) => {
    if (!detail) return;
    setHistoryLoading(true);
    try {
      const res = await adminApi.requestHistory(detail.id, before);
      setHistoryItems(res.items);
      setHistoryNext(res.nextCursor);
      if (nextStack) setHistoryStack(nextStack);
    } finally {
      setHistoryLoading(false);
    }
  };

  const loadReportPage = async (before?: string, nextStack?: (string | undefined)[]) => {
    if (!detail) return;
    setReportLoading(true);
    try {
      const res = await adminApi.requestReports(detail.id, before);
      setReportItems(res.items);
      setReportNext(res.nextCursor);
      if (nextStack) setReportStack(nextStack);
    } finally {
      setReportLoading(false);
    }
  };

  const handleReview = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!detail) return;
    if ((reviewDecision === 'needs_info' || reviewDecision === 'invalid') && reviewReason.trim().length < 3) {
      setActionFeedback('Vui lòng nhập lý do ít nhất 3 ký tự.');
      return;
    }
    setReviewSubmitting(true);
    setActionFeedback(null);
    try {
      await adminApi.reviewRequest(detail.id, detail.revision, reviewDecision, reviewReason.trim());
      setActionFeedback('Đã cập nhật trạng thái xác minh và gửi thông báo.');
      await Promise.all([loadDetail(detail.id), loadPage(cursorStack[cursorStack.length - 1])]);
    } catch (err) {
      setActionFeedback(err instanceof ApiClientError ? err.message : 'Thao tác thất bại.');
    } finally {
      setReviewSubmitting(false);
    }
  };

  const filteredItems = useMemo(() => {
    const q = search.trim().toLowerCase();
    return items.filter(item => {
      if (filterKey === 'sos' && !item.isEmergency) return false;
      if (filterKey === 'pending' && item.verification !== 'pending') return false;
      if (filterKey === 'needs_info' && item.verification !== 'needs_info') return false;
      if (filterKey === 'waiting' && item.stage !== 'waiting') return false;
      if (filterKey === 'accepted' && item.stage !== 'accepted') return false;
      if (filterKey === 'completed' && item.stage !== 'completed') return false;
      if (!q) return true;
      return (
        item.id.toLowerCase().includes(q) ||
        (item.address ?? '').toLowerCase().includes(q) ||
        (item.contact?.name ?? '').toLowerCase().includes(q) ||
        (item.contact?.phone ?? '').toLowerCase().includes(q)
      );
    });
  }, [items, filterKey, search]);

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-slate-900">Yêu cầu cứu trợ & Xác minh</h1>
          <p className="text-sm text-slate-500">Hiển thị tối đa 50 yêu cầu mỗi trang, bấm từng dòng để kiểm tra ảnh, lịch sử và xác minh.</p>
        </div>
        <button
          type="button"
          onClick={() => loadPage(cursorStack[cursorStack.length - 1])}
          className="inline-flex items-center gap-2 rounded-xl border border-slate-200 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
        >
          <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
          Làm mới
        </button>
      </div>

      <div className="flex flex-wrap items-center gap-3 rounded-2xl border border-slate-200 bg-white p-3.5 shadow-xs">
        <div className="relative min-w-[220px] flex-1">
          <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
          <input
            type="text"
            placeholder="Tìm trong trang theo địa chỉ, SĐT, tên, mã..."
            value={search}
            onChange={e => setSearch(e.target.value)}
            className="w-full rounded-xl border border-slate-200 py-2 pr-3 pl-9 text-sm focus:border-teal-600 focus:outline-none"
          />
        </div>
        <div className="flex flex-wrap gap-1.5">
          {[
            { id: 'all', label: 'Tất cả' },
            { id: 'sos', label: 'SOS khẩn cấp' },
            { id: 'pending', label: 'Chờ xác minh' },
            { id: 'needs_info', label: 'Cần bổ sung' },
            { id: 'waiting', label: 'Đang chờ nhận' },
            { id: 'accepted', label: 'Đang cứu hộ' },
            { id: 'completed', label: 'Hoàn thành' },
          ].map(f => (
            <button
              key={f.id}
              type="button"
              onClick={() => setFilterKey(f.id)}
              className={`rounded-lg px-3 py-1.5 text-xs font-semibold transition ${
                filterKey === f.id
                  ? 'bg-teal-700 text-white'
                  : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
              }`}
            >
              {f.label}
            </button>
          ))}
        </div>
      </div>

      {error && <div className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}

      <div className="grid gap-5 lg:grid-cols-12">
        <div className={selectedId ? 'lg:col-span-7' : 'lg:col-span-12'}>
          <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                  <tr>
                    <th className="px-4 py-3">Yêu cầu / Địa chỉ</th>
                    <th className="px-4 py-3">Người liên hệ</th>
                    <th className="px-4 py-3">Mức độ</th>
                    <th className="px-4 py-3">Trạng thái</th>
                    <th className="px-4 py-3">Thời gian</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {filteredItems.length === 0 ? (
                    <tr>
                      <td colSpan={5} className="px-4 py-10 text-center text-slate-400">
                        {loading ? 'Đang tải...' : 'Không có yêu cầu phù hợp trên trang này.'}
                      </td>
                    </tr>
                  ) : (
                    filteredItems.map(r => (
                      <tr
                        key={r.id}
                        onClick={() => {
                          setSelectedId(r.id);
                          setSearchParams({ id: r.id });
                        }}
                        className={`cursor-pointer transition hover:bg-slate-50 ${
                          selectedId === r.id ? 'bg-teal-50/70' : ''
                        }`}
                      >
                        <td className="px-4 py-3">
                          <div className="flex items-center gap-1.5">
                            {r.isEmergency && (
                              <span className="inline-flex items-center gap-0.5 rounded bg-red-600 px-1.5 py-0.5 text-[10px] font-bold text-white">
                                <ShieldAlert className="h-3 w-3" /> SOS
                              </span>
                            )}
                            <span className="font-semibold text-slate-900 line-clamp-1">{r.address || r.id}</span>
                          </div>
                          <div className="mt-0.5 text-xs text-slate-500">
                            {r.people} người • {r.types.join(', ')}
                          </div>
                        </td>
                        <td className="px-4 py-3 text-xs">
                          <div className="font-medium text-slate-800">{r.contact?.name || '—'}</div>
                          <div className="text-slate-500">{r.contact?.phone || '—'}</div>
                        </td>
                        <td className="px-4 py-3 text-xs font-semibold text-slate-700">{r.urgency}</td>
                        <td className="px-4 py-3">
                          <div className="flex flex-wrap gap-1">
                            <StatusBadge label={STAGE_LABELS[r.stage] ?? r.stage} tone={stageTone(r.stage)} />
                            <StatusBadge
                              label={VERIFICATION_LABELS[r.verification] ?? r.verification}
                              tone={verificationTone(r.verification)}
                            />
                          </div>
                        </td>
                        <td className="whitespace-nowrap px-4 py-3 text-xs text-slate-500">{formatDateTime(r.createdAt)}</td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </div>

          <PaginationBar
            currentPage={currentPage}
            currentCount={items.length}
            hasPrevious={currentPage > 1}
            hasNext={nextCursor !== null}
            loading={loading}
            onPrevious={() => {
              const prev = cursorStack.slice(0, -1);
              void loadPage(prev[prev.length - 1], prev);
            }}
            onNext={() => {
              if (!nextCursor) return;
              const nextStack = [...cursorStack, nextCursor];
              void loadPage(nextCursor, nextStack);
            }}
          />
        </div>

        {selectedId && (
          <div className="lg:col-span-5">
            <div className="sticky top-4 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
              <div className="flex items-start justify-between gap-2 border-b border-slate-100 pb-3">
                <div>
                  <h2 className="text-base font-bold text-slate-900">Chi tiết yêu cầu cứu trợ</h2>
                  <p className="mt-0.5 font-mono text-[11px] text-slate-400">#{selectedId} (rev {detail?.revision ?? '—'})</p>
                </div>
                <button
                  type="button"
                  onClick={() => {
                    setSelectedId(null);
                    setSearchParams({});
                  }}
                  className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-600"
                >
                  <X className="h-5 w-5" />
                </button>
              </div>

              {detailLoading || !detail ? (
                <div className="py-12 text-center text-sm text-slate-400">Đang tải chi tiết...</div>
              ) : (
                <div className="mt-3 space-y-4">
                  <div className="flex flex-wrap gap-1.5 border-b border-slate-100 pb-2">
                    {[
                      { id: 'info', label: 'Thông tin & Duyệt' },
                      { id: 'similar', label: 'Kiểm tra trùng', icon: Copy },
                      { id: 'history', label: 'Lịch sử', icon: History },
                      { id: 'reports', label: 'Báo cáo sai phạm', icon: AlertCircle },
                    ].map(tab => (
                      <button
                        key={tab.id}
                        type="button"
                        onClick={() => {
                          setDetailTab(tab.id as typeof detailTab);
                          if (tab.id === 'similar' && similar.length === 0) void loadSimilar();
                        }}
                        className={`rounded-lg px-2.5 py-1 text-xs font-semibold ${
                          detailTab === tab.id ? 'bg-slate-900 text-white' : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                        }`}
                      >
                        {tab.label}
                      </button>
                    ))}
                  </div>

                  {detailTab === 'info' && (
                    <div className="max-h-[68vh] space-y-4 overflow-y-auto pr-1 text-sm">
                      <div className="rounded-xl bg-slate-50 p-3 space-y-1.5">
                        <div className="flex flex-wrap items-center gap-1.5">
                          {detail.isEmergency && <StatusBadge label="SOS KHẨN CẤP" tone="red" />}
                          <StatusBadge label={STAGE_LABELS[detail.stage] ?? detail.stage} tone={stageTone(detail.stage)} />
                          <StatusBadge
                            label={VERIFICATION_LABELS[detail.verification] ?? detail.verification}
                            tone={verificationTone(detail.verification)}
                          />
                        </div>
                        <div className="font-semibold text-slate-900">{detail.data.address}</div>
                        {detail.data.landmark && <div className="text-xs text-slate-600">Mốc chỉ đường: {detail.data.landmark}</div>}
                        <div className="text-xs text-slate-600">
                          Liên hệ: <strong>{detail.contact?.name}</strong> • {detail.contact?.phone || 'Không có SĐT'}
                        </div>
                        <div className="text-xs text-slate-600">
                          Tọa độ: {detail.data.latitude.toFixed(5)}, {detail.data.longitude.toFixed(5)}
                        </div>
                        <p className="pt-1 text-slate-700">{detail.data.description}</p>
                        {detail.reviewReason && (
                          <div className="rounded-lg bg-amber-50 px-2.5 py-1.5 text-xs text-amber-800">
                            Ghi chú xác minh: {detail.reviewReason}
                          </div>
                        )}
                      </div>

                      {detail.evidence.length > 0 && (
                        <div>
                          <div className="mb-1.5 text-xs font-bold uppercase text-slate-500">
                            Ảnh đính kèm ({detail.evidence.length})
                          </div>
                          <div className="flex flex-wrap gap-2">
                            {detail.evidence.map(ev => (
                              <AuthImage key={ev.id} path={`/evidence/${ev.id}?thumbnail=1`} alt="Ảnh yêu cầu" />
                            ))}
                          </div>
                        </div>
                      )}

                      {detail.outcome && (
                        <div className="rounded-xl border border-emerald-200 bg-emerald-50/70 p-3 text-xs space-y-1">
                          <div className="font-bold text-emerald-900">
                            Kết quả cứu hộ {detail.outcome.teamName ? `(${detail.outcome.teamName})` : ''}
                          </div>
                          <div>Tiếp cận: {detail.outcome.peopleReached ?? '—'} người • Hoàn thành: {formatDateTime(detail.outcome.completedAt)}</div>
                          {detail.outcome.notes && <div>Ghi chú: {detail.outcome.notes}</div>}
                          {detail.completionEvidence.length > 0 && (
                            <div className="flex flex-wrap gap-2 pt-2">
                              {detail.completionEvidence.map(ev => (
                                <AuthImage key={ev.id} path={`/evidence/${ev.id}?thumbnail=1`} alt="Ảnh hoàn thành" className="h-16 w-16" />
                              ))}
                            </div>
                          )}
                        </div>
                      )}

                      {hasPermission('requests:review') &&
                        detail.stage !== 'completed' &&
                        detail.stage !== 'cancelled' && (
                          <form onSubmit={handleReview} className="space-y-2.5 rounded-xl border border-slate-200 p-3">
                            <div className="text-xs font-bold uppercase text-slate-600">Xác minh yêu cầu</div>
                            {actionFeedback && (
                              <div className="rounded-lg bg-teal-50 px-3 py-2 text-xs text-teal-800">{actionFeedback}</div>
                            )}
                            <div className="grid grid-cols-3 gap-1.5">
                              {[
                                { id: 'valid', label: 'Hợp lệ' },
                                { id: 'needs_info', label: 'Cần bổ sung' },
                                { id: 'invalid', label: 'Không hợp lệ' },
                              ].map(opt => (
                                <button
                                  key={opt.id}
                                  type="button"
                                  onClick={() => setReviewDecision(opt.id as typeof reviewDecision)}
                                  className={`rounded-lg border px-2 py-1.5 text-xs font-semibold ${
                                    reviewDecision === opt.id
                                      ? 'border-teal-700 bg-teal-700 text-white'
                                      : 'border-slate-200 bg-white text-slate-700'
                                  }`}
                                >
                                  {opt.label}
                                </button>
                              ))}
                            </div>
                            <textarea
                              rows={2}
                              value={reviewReason}
                              onChange={e => setReviewReason(e.target.value)}
                              placeholder="Ghi chú/lý do gửi người dân & đội cứu hộ..."
                              className="w-full rounded-xl border border-slate-200 px-3 py-2 text-xs focus:border-teal-600 focus:outline-none"
                            />
                            <button
                              type="submit"
                              disabled={reviewSubmitting}
                              className="inline-flex w-full items-center justify-center gap-1.5 rounded-xl bg-teal-700 py-2 text-xs font-semibold text-white hover:bg-teal-800 disabled:opacity-50"
                            >
                              <Check className="h-4 w-4" />
                              {reviewSubmitting ? 'Đang lưu...' : 'Lưu kết quả xác minh'}
                            </button>
                          </form>
                        )}
                    </div>
                  )}

                  {detailTab === 'similar' && (
                    <div className="max-h-[60vh] space-y-2.5 overflow-y-auto text-xs">
                      {similar.length === 0 ? (
                        <p className="py-6 text-center text-slate-400">Không phát hiện yêu cầu tương tự gần đây.</p>
                      ) : (
                        similar.map(s => (
                          <div key={s.id} className="rounded-xl border border-slate-200 p-3">
                            <div className="flex items-center justify-between font-semibold text-slate-800">
                              <span>Cách ~{s.distanceMetres}m {s.sameCoordinates ? '(Cùng tọa độ)' : ''}</span>
                              <span>Độ trùng: {Math.round(s.contentSimilarity * 100)}%</span>
                            </div>
                            <p className="mt-1 text-slate-600">{s.description}</p>
                            <button
                              type="button"
                              onClick={() => setSelectedId(s.id)}
                              className="mt-1.5 font-semibold text-teal-700 hover:underline"
                            >
                              Mở yêu cầu này →
                            </button>
                          </div>
                        ))
                      )}
                    </div>
                  )}

                  {detailTab === 'history' && (
                    <div className="max-h-[60vh] space-y-2 overflow-y-auto text-xs">
                      {historyItems.map(h => (
                        <div key={h.id} className="rounded-xl border border-slate-100 bg-slate-50 px-3 py-2">
                          <div className="flex justify-between font-semibold text-slate-800">
                            <span>{h.action} (rev {h.revision})</span>
                            <span className="text-slate-400">{formatDateTime(h.at)}</span>
                          </div>
                          {Object.keys(h.details).length > 0 && (
                            <div className="mt-0.5 text-slate-600">{JSON.stringify(h.details)}</div>
                          )}
                        </div>
                      ))}
                      <PaginationBar
                        currentPage={historyStack.length}
                        currentCount={historyItems.length}
                        hasPrevious={historyStack.length > 1}
                        hasNext={historyNext !== null}
                        loading={historyLoading}
                        onPrevious={() => {
                          const prev = historyStack.slice(0, -1);
                          void loadHistoryPage(prev[prev.length - 1], prev);
                        }}
                        onNext={() => {
                          if (!historyNext) return;
                          void loadHistoryPage(historyNext, [...historyStack, historyNext]);
                        }}
                      />
                    </div>
                  )}

                  {detailTab === 'reports' && (
                    <div className="max-h-[60vh] space-y-2 overflow-y-auto text-xs">
                      {reportItems.length === 0 ? (
                        <p className="py-6 text-center text-slate-400">Chưa có báo cáo sai phạm nào.</p>
                      ) : (
                        reportItems.map(rep => (
                          <div key={rep.id} className="rounded-xl border border-amber-200 bg-amber-50 p-3">
                            <div className="font-semibold text-amber-900">{rep.reason}</div>
                            <div className="mt-1 text-amber-700">{formatDateTime(rep.at)}</div>
                          </div>
                        ))
                      )}
                      <PaginationBar
                        currentPage={reportStack.length}
                        currentCount={reportItems.length}
                        hasPrevious={reportStack.length > 1}
                        hasNext={reportNext !== null}
                        loading={reportLoading}
                        onPrevious={() => {
                          const prev = reportStack.slice(0, -1);
                          void loadReportPage(prev[prev.length - 1], prev);
                        }}
                        onNext={() => {
                          if (!reportNext) return;
                          void loadReportPage(reportNext, [...reportStack, reportNext]);
                        }}
                      />
                    </div>
                  )}
                </div>
              )}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
