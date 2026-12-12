import { ChevronLeft, ChevronRight, Loader2 } from 'lucide-react';
import { PAGE_SIZE } from '../lib/api';

interface PaginationBarProps {
  currentPage: number;
  currentCount: number;
  totalCount?: number | null;
  hasPrevious: boolean;
  hasNext: boolean;
  loading?: boolean;
  pageSize?: number;
  onPrevious: () => void;
  onNext: () => void;
}

export function PaginationBar({
  currentPage,
  currentCount,
  totalCount,
  hasPrevious,
  hasNext,
  loading = false,
  pageSize = PAGE_SIZE,
  onPrevious,
  onNext,
}: PaginationBarProps) {
  if (currentPage <= 1 && !hasPrevious && !hasNext) {
    return null;
  }

  const start = currentCount <= 0 ? 0 : (currentPage - 1) * pageSize + 1;
  const end = currentCount <= 0 ? 0 : start + currentCount - 1;
  const rangeText =
    currentCount <= 0
      ? `Trang ${currentPage}`
      : `Trang ${currentPage} • ${start}–${end}${totalCount != null ? ` / ${totalCount}` : ''}`;

  return (
    <div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-slate-200 bg-white px-4 py-2.5 shadow-xs">
      <div className="flex items-center gap-2 text-sm font-medium text-slate-700">
        {loading && <Loader2 className="h-4 w-4 animate-spin text-teal-700" />}
        <span>{rangeText}</span>
        <span className="text-xs font-normal text-slate-400">({pageSize} mục/trang)</span>
      </div>
      <div className="flex items-center gap-2">
        <button
          type="button"
          disabled={!hasPrevious || loading}
          onClick={onPrevious}
          className="inline-flex items-center gap-1 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-sm font-medium text-slate-700 transition hover:bg-slate-50 disabled:cursor-not-allowed disabled:opacity-45"
        >
          <ChevronLeft className="h-4 w-4" />
          Trang trước
        </button>
        <button
          type="button"
          disabled={!hasNext || loading}
          onClick={onNext}
          className="inline-flex items-center gap-1 rounded-lg bg-teal-700 px-3 py-1.5 text-sm font-medium text-white transition hover:bg-teal-800 disabled:cursor-not-allowed disabled:opacity-45"
        >
          Trang sau
          <ChevronRight className="h-4 w-4" />
        </button>
      </div>
    </div>
  );
}
