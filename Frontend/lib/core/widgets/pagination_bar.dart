import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

const int kAppPageSize = 50;

int clampPage(int page, int totalItems, {int pageSize = kAppPageSize}) {
  if (totalItems <= 0) return 1;
  final maxPage = math.max(1, (totalItems + pageSize - 1) ~/ pageSize);
  return page.clamp(1, maxPage);
}

List<T> paginateSlice<T>(
  List<T> items,
  int page, {
  int pageSize = kAppPageSize,
}) {
  if (items.isEmpty) return const [];
  final safePage = clampPage(page, items.length, pageSize: pageSize);
  final start = (safePage - 1) * pageSize;
  final end = math.min(start + pageSize, items.length);
  return items.sublist(start, end);
}

bool hasNextPagedItem(
  int page,
  int loadedCount, {
  bool hasRemoteMore = false,
  int pageSize = kAppPageSize,
}) {
  if (page * pageSize < loadedCount) return true;
  return hasRemoteMore;
}

class PaginationBar extends StatelessWidget {
  final int currentPage;
  final int currentCount;
  final int? totalCount;
  final bool hasPrevious;
  final bool hasNext;
  final bool loading;
  final int pageSize;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const PaginationBar({
    super.key,
    required this.currentPage,
    required this.currentCount,
    this.totalCount,
    required this.hasPrevious,
    required this.hasNext,
    this.loading = false,
    this.pageSize = kAppPageSize,
    this.onPrevious,
    this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    if (currentPage <= 1 && !hasPrevious && !hasNext) {
      return const SizedBox.shrink();
    }

    final start = currentCount <= 0 ? 0 : (currentPage - 1) * pageSize + 1;
    final end = currentCount <= 0 ? 0 : start + currentCount - 1;
    final rangeLabel = currentCount <= 0
        ? 'Trang $currentPage'
        : 'Trang $currentPage • $start–$end'
            '${totalCount != null ? ' / $totalCount' : ''}';

    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            rangeLabel,
            textAlign: TextAlign.center,
            style: AppTypography.secondaryMedium.copyWith(
              fontSize: 13,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: hasPrevious && !loading ? onPrevious : null,
                  icon: const Icon(Icons.chevron_left, size: 18),
                  label: const Text('Trang trước'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: hasNext && !loading ? onNext : null,
                  icon: loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.chevron_right, size: 18),
                  label: Text(loading ? 'Đang tải...' : 'Trang sau'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
