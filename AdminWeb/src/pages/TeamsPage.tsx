import { useCallback, useEffect, useState } from 'react';
import { CheckCircle2, FileText, RefreshCw, Search, ShieldOff, X, XCircle } from 'lucide-react';
import { useAuth } from '../components/AuthProvider';
import { PaginationBar } from '../components/PaginationBar';
import { StatusBadge, teamStatusTone } from '../components/StatusBadge';
import { adminApi, ApiClientError, fetchAuthorizedBlob } from '../lib/api';
import { formatBytes, formatDateTime, TEAM_STATUS_LABELS, vietnamProvinces } from '../lib/vietnam';
import type { RescueTeamSummary, TeamDocument } from '../types/api';

export function TeamsPage() {
  const { hasPermission } = useAuth();
  const [items, setItems] = useState<RescueTeamSummary[]>([]);
  const [total, setTotal] = useState<number | null>(null);
  const [cursorStack, setCursorStack] = useState<(string | undefined)[]>([undefined]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [statusFilter, setStatusFilter] = useState('pending');
  const [provinceFilter, setProvinceFilter] = useState('');
  const [searchInput, setSearchInput] = useState('');
  const [searchQuery, setSearchQuery] = useState('');

  const [selected, setSelected] = useState<RescueTeamSummary | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [reviewReason, setReviewReason] = useState('');
  const [reviewing, setReviewing] = useState(false);

  const [previewDoc, setPreviewDoc] = useState<{ title: string; mimeType: string; url: string } | null>(null);

  const loadPage = useCallback(
    async (before?: string, stackOverride?: (string | undefined)[]) => {
      setLoading(true);
      setError(null);
      try {
        const res = await adminApi.listTeams({
          status: statusFilter === 'all' ? undefined : statusFilter,
          province: provinceFilter || undefined,
          search: searchQuery || undefined,
          before,
        });
        setItems(res.items);
        setNextCursor(res.nextCursor);
        setTotal(res.total ?? null);
        if (stackOverride) setCursorStack(stackOverride);
      } catch (err) {
        setError(err instanceof ApiClientError ? err.message : 'Chưa tải được danh sách đội cứu hộ.');
      } finally {
        setLoading(false);
      }
    },
    [statusFilter, provinceFilter, searchQuery],
  );

  useEffect(() => {
    void loadPage(undefined, [undefined]);
  }, [loadPage]);

  async function openDetail(id: string) {
    setDetailLoading(true);
    setReviewReason('');
    try {
      const detail = await adminApi.getTeam(id);
      setSelected(detail);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tải được chi tiết đội cứu hộ.');
    } finally {
      setDetailLoading(false);
    }
  }

  async function handleReview(decision: 'approved' | 'rejected' | 'suspended') {
    if (!selected) return;
    if ((decision === 'rejected' || decision === 'suspended') && reviewReason.trim().length < 3) {
      setError('Vui lòng nhập lý do từ chối hoặc tạm đình chỉ (tối thiểu 3 ký tự).');
      return;
    }
    setReviewing(true);
    setError(null);
    try {
      const updated = await adminApi.reviewTeam(selected.accountId, decision, reviewReason.trim());
      setSelected(updated);
      setReviewReason('');
      await loadPage(cursorStack[cursorStack.length - 1]);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không thể xét duyệt hồ sơ đội.');
    } finally {
      setReviewing(false);
    }
  }

  async function openDocument(doc: TeamDocument) {
    try {
      const { blob, contentType } = await fetchAuthorizedBlob(`/teams/documents/${doc.id}`);
      const url = URL.createObjectURL(blob);
      setPreviewDoc({ title: doc.title || doc.originalName, mimeType: doc.mimeType || contentType, url });
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không tải được tài liệu minh chứng.');
    }
  }

  function closePreview() {
    if (previewDoc) {
      URL.revokeObjectURL(previewDoc.url);
      setPreviewDoc(null);
    }
  }

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-slate-900">Quản lý & Xét duyệt Đội cứu hộ</h1>
          <p className="text-sm text-slate-500">Kiểm tra hồ sơ pháp lý, phương tiện, nhân sự và phê duyệt đội cứu hộ theo 50 mục/trang.</p>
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
        <form
          onSubmit={e => {
            e.preventDefault();
            setSearchQuery(searchInput);
          }}
          className="relative flex min-w-[220px] flex-1 gap-2"
        >
          <div className="relative flex-1">
            <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
            <input
              type="text"
              placeholder="Tìm tên đội, đội trưởng, SĐT..."
              value={searchInput}
              onChange={e => setSearchInput(e.target.value)}
              className="w-full rounded-xl border border-slate-200 py-2 pr-3 pl-9 text-sm focus:border-teal-600 focus:outline-none"
            />
          </div>
          <button type="submit" className="rounded-xl bg-slate-900 px-3.5 py-2 text-xs font-semibold text-white">
            Tìm
          </button>
        </form>

        <select
          value={provinceFilter}
          onChange={e => setProvinceFilter(e.target.value)}
          className="rounded-xl border border-slate-200 px-3 py-2 text-sm"
        >
          <option value="">Tất cả Tỉnh/TP</option>
          {vietnamProvinces.map(p => (
            <option key={p} value={p}>{p}</option>
          ))}
        </select>

        <div className="flex flex-wrap gap-1.5">
          {[
            { id: 'pending', label: 'Chờ duyệt' },
            { id: 'approved', label: 'Đã duyệt' },
            { id: 'rejected', label: 'Từ chối' },
            { id: 'suspended', label: 'Tạm đình chỉ' },
            { id: 'all', label: 'Tất cả' },
          ].map(tab => (
            <button
              key={tab.id}
              type="button"
              onClick={() => setStatusFilter(tab.id)}
              className={`rounded-lg px-3 py-1.5 text-xs font-semibold ${
                statusFilter === tab.id ? 'bg-teal-700 text-white' : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
              }`}
            >
              {tab.label}
            </button>
          ))}
        </div>
      </div>

      {error && <div className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}

      <div className="grid gap-5 lg:grid-cols-12">
        <div className={selected ? 'lg:col-span-7' : 'lg:col-span-12'}>
          <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
            <div className="overflow-x-auto">
              <table className="w-full text-left text-sm">
                <thead className="bg-slate-50 text-xs uppercase text-slate-500">
                  <tr>
                    <th className="px-4 py-3">Đội cứu hộ</th>
                    <th className="px-4 py-3">Địa bàn</th>
                    <th className="px-4 py-3">Nhân sự & Tài liệu</th>
                    <th className="px-4 py-3">Trạng thái</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {items.length === 0 ? (
                    <tr>
                      <td colSpan={4} className="px-4 py-10 text-center text-slate-400">
                        {loading ? 'Đang tải...' : 'Không có hồ sơ đội cứu hộ nào phù hợp.'}
                      </td>
                    </tr>
                  ) : (
                    items.map(t => (
                      <tr
                        key={t.accountId}
                        onClick={() => void openDetail(t.accountId)}
                        className={`cursor-pointer transition hover:bg-slate-50 ${
                          selected?.accountId === t.accountId ? 'bg-teal-50/70' : ''
                        }`}
                      >
                        <td className="px-4 py-3">
                          <div className="font-semibold text-slate-900">{t.teamName}</div>
                          <div className="text-xs text-slate-500">
                            Đội trưởng: {t.leaderName} • {t.contactPhone}
                          </div>
                        </td>
                        <td className="px-4 py-3 text-xs text-slate-700">
                          <div className="font-medium">{t.province}</div>
                          <div className="text-slate-400 line-clamp-1">{t.communes.join(', ')}</div>
                        </td>
                        <td className="px-4 py-3 text-xs text-slate-600">
                          {t.memberCount} thành viên • {t.documentCount ?? 0} minh chứng
                        </td>
                        <td className="px-4 py-3">
                          <StatusBadge
                            label={TEAM_STATUS_LABELS[t.status] ?? t.status}
                            tone={teamStatusTone(t.status)}
                          />
                        </td>
                      </tr>
                    ))
                  )}
                </tbody>
              </table>
            </div>
          </div>

          <PaginationBar
            currentPage={cursorStack.length}
            currentCount={items.length}
            totalCount={total}
            hasPrevious={cursorStack.length > 1}
            hasNext={nextCursor !== null}
            loading={loading}
            onPrevious={() => {
              const prev = cursorStack.slice(0, -1);
              void loadPage(prev[prev.length - 1], prev);
            }}
            onNext={() => {
              if (!nextCursor) return;
              void loadPage(nextCursor, [...cursorStack, nextCursor]);
            }}
          />
        </div>

        {selected && (
          <div className="lg:col-span-5">
            <div className="sticky top-4 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm space-y-4">
              <div className="flex items-start justify-between border-b border-slate-100 pb-3">
                <div>
                  <h2 className="text-base font-bold text-slate-900">{selected.teamName}</h2>
                  <p className="text-xs text-slate-500">Cập nhật: {formatDateTime(selected.updatedAt)}</p>
                </div>
                <button type="button" onClick={() => setSelected(null)} className="text-slate-400 hover:text-slate-600">
                  <X className="h-5 w-5" />
                </button>
              </div>

              {detailLoading ? (
                <div className="py-10 text-center text-sm text-slate-400">Đang tải hồ sơ...</div>
              ) : (
                <>
                  <div className="rounded-xl bg-slate-50 p-3.5 text-xs space-y-1.5">
                    <div>
                      Trạng thái:{' '}
                      <StatusBadge label={TEAM_STATUS_LABELS[selected.status] ?? selected.status} tone={teamStatusTone(selected.status)} />
                    </div>
                    <div>Người phụ trách: <strong>{selected.leaderName}</strong> {selected.leaderIdNumber ? `• CCCD: ${selected.leaderIdNumber}` : ''}</div>
                    <div>SĐT liên hệ: <strong>{selected.contactPhone}</strong></div>
                    <div>Địa bàn: <strong>{selected.province}</strong> ({selected.communes.join(', ')})</div>
                    <div>Số thành viên: <strong>{selected.memberCount}</strong></div>
                    {selected.vehicles && <div>Phương tiện: {selected.vehicles}</div>}
                    {selected.supplies && <div>Vật tư: {selected.supplies}</div>}
                    {selected.capabilities && <div>Năng lực: {selected.capabilities}</div>}
                    {selected.reviewReason && (
                      <div className="mt-1 rounded-lg bg-amber-50 px-2.5 py-1.5 text-amber-900">
                        Lý do xét duyệt: {selected.reviewReason}
                      </div>
                    )}
                  </div>

                  <div>
                    <div className="mb-2 text-xs font-bold uppercase text-slate-500">
                      Tài liệu minh chứng ({selected.documents.length})
                    </div>
                    {selected.documents.length === 0 ? (
                      <p className="text-xs text-slate-400">Chưa có tài liệu đính kèm.</p>
                    ) : (
                      <div className="space-y-2">
                        {selected.documents.map(doc => (
                          <button
                            key={doc.id}
                            type="button"
                            onClick={() => void openDocument(doc)}
                            className="flex w-full items-center justify-between rounded-xl border border-slate-200 px-3 py-2 text-left text-xs hover:bg-slate-50"
                          >
                            <span className="flex items-center gap-2 font-medium text-slate-800">
                              <FileText className="h-4 w-4 text-teal-700" />
                              {doc.title || doc.originalName}
                            </span>
                            <span className="text-slate-400">{formatBytes(doc.byteLength)}</span>
                          </button>
                        ))}
                      </div>
                    )}
                  </div>

                  {hasPermission('teams:manage') && (
                    <div className="space-y-2.5 border-t border-slate-100 pt-3">
                      <textarea
                        rows={2}
                        value={reviewReason}
                        onChange={e => setReviewReason(e.target.value)}
                        placeholder="Ghi chú/Lý do (bắt buộc khi Từ chối hoặc Tạm đình chỉ)..."
                        className="w-full rounded-xl border border-slate-200 px-3 py-2 text-xs focus:border-teal-600 focus:outline-none"
                      />
                      <div className="grid grid-cols-3 gap-2">
                        <button
                          type="button"
                          disabled={reviewing}
                          onClick={() => void handleReview('approved')}
                          className="inline-flex items-center justify-center gap-1 rounded-xl bg-emerald-600 py-2 text-xs font-semibold text-white hover:bg-emerald-700 disabled:opacity-50"
                        >
                          <CheckCircle2 className="h-3.5 w-3.5" />
                          Phê duyệt
                        </button>
                        <button
                          type="button"
                          disabled={reviewing}
                          onClick={() => void handleReview('rejected')}
                          className="inline-flex items-center justify-center gap-1 rounded-xl bg-amber-600 py-2 text-xs font-semibold text-white hover:bg-amber-700 disabled:opacity-50"
                        >
                          <XCircle className="h-3.5 w-3.5" />
                          Từ chối
                        </button>
                        <button
                          type="button"
                          disabled={reviewing}
                          onClick={() => void handleReview('suspended')}
                          className="inline-flex items-center justify-center gap-1 rounded-xl bg-red-600 py-2 text-xs font-semibold text-white hover:bg-red-700 disabled:opacity-50"
                        >
                          <ShieldOff className="h-3.5 w-3.5" />
                          Đình chỉ
                        </button>
                      </div>
                    </div>
                  )}
                </>
              )}
            </div>
          </div>
        )}
      </div>

      {previewDoc && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 p-4" onClick={closePreview}>
          <div className="flex h-[88vh] w-full max-w-4xl flex-col overflow-hidden rounded-2xl bg-white shadow-2xl" onClick={e => e.stopPropagation()}>
            <div className="flex items-center justify-between border-b border-slate-200 px-4 py-3">
              <div className="font-semibold text-slate-900">{previewDoc.title}</div>
              <button type="button" onClick={closePreview} className="rounded-lg p-1 text-slate-500 hover:bg-slate-100">
                <X className="h-5 w-5" />
              </button>
            </div>
            <div className="flex-1 overflow-auto bg-slate-100 p-3">
              {previewDoc.mimeType.includes('pdf') ? (
                <iframe src={previewDoc.url} title={previewDoc.title} className="h-full w-full rounded-lg border border-slate-200 bg-white" />
              ) : (
                <div className="flex h-full items-center justify-center">
                  <img src={previewDoc.url} alt={previewDoc.title} className="max-h-full max-w-full rounded-lg object-contain" />
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
