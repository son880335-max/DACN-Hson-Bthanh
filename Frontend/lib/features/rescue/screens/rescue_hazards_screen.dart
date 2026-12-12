import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_presentation.dart';
import '../../../core/data/vietnam_regions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/evidence_preview.dart';
import '../../../core/widgets/pagination_bar.dart';
import '../../../core/widgets/vietnam_map_widget.dart';
import '../widgets/hazard_report_sheet.dart';

class RescueHazardsScreen extends StatefulWidget {
  const RescueHazardsScreen({super.key, required this.province});

  final String province;

  @override
  State<RescueHazardsScreen> createState() => _RescueHazardsScreenState();
}

class _RescueHazardsScreenState extends State<RescueHazardsScreen> {
  final _scrollCtrl = ScrollController();
  List<Map<String, dynamic>> _hazards = [];
  List<Map<String, dynamic>> _mapOverviewHazards = [];
  String? _nextCursor;
  int? _totalRemote;
  int _currentPage = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _online = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final localPending = reliefRepository
        .hazardsForProvince(widget.province)
        .where((h) => h['localOnly'] == true)
        .toList();
    try {
      final page = await reliefRepository.mapHazardsPage(
        province: widget.province,
      );
      final remote = List<Map<String, dynamic>>.from(page['items'] as List);
      var mapHazards = remote;
      try {
        final overview = await reliefRepository.mapOverview(
          province: widget.province,
        );
        mapHazards = (overview['hazards'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _online = true;
          _currentPage = 1;
          _hazards = [
            ...localPending,
            ...remote.where((r) => !localPending.any((l) => l['id'] == r['id'])),
          ];
          _mapOverviewHazards = [
            ...localPending,
            ...mapHazards.where(
              (r) => !localPending.any((l) => l['id'] == r['id']),
            ),
          ];
          _nextCursor = page['nextCursor']?.toString();
          _totalRemote = (page['total'] as int?) ?? _hazards.length;
        });
      }
    } catch (_) {
      final offline = reliefRepository.hazardsForProvince(widget.province);
      if (mounted) {
        setState(() {
          _online = false;
          _currentPage = 1;
          _hazards = offline;
          _mapOverviewHazards = offline;
          _nextCursor = null;
          _totalRemote = null;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _goNextPage(int safePage) async {
    if (safePage * kAppPageSize < _hazards.length) {
      setState(() => _currentPage = safePage + 1);
      _scrollToTop();
      return;
    }
    if (!_online || _loadingMore || _nextCursor == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await reliefRepository.mapHazardsPage(
        province: widget.province,
        before: _nextCursor,
      );
      if (!mounted) return;
      final fetched = List<Map<String, dynamic>>.from(page['items'] as List);
      setState(() {
        _hazards = [
          ..._hazards,
          ...fetched.where((r) => !_hazards.any((x) => x['id'] == r['id'])),
        ];
        _nextCursor = page['nextCursor']?.toString();
        _totalRemote = (page['total'] as int?) ?? _totalRemote;
        _currentPage = safePage + 1;
      });
      _scrollToTop();
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _openLocalPhoto(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 460),
              child: InteractiveViewer(
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Đóng'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bounds = vietnamProvinceBounds[widget.province];
    final mapPoints = _mapOverviewHazards
        .where((h) => h['latitude'] != null && h['longitude'] != null)
        .map(
          (h) => MapHazardPoint(
            id: (h['id'] ?? '').toString(),
            latitude: (h['latitude'] as num).toDouble(),
            longitude: (h['longitude'] as num).toDouble(),
            severity: (h['severity'] ?? 'danger').toString(),
            kind: (h['kind'] ?? 'road_blocked').toString(),
            title: (h['title'] ?? '').toString(),
            radiusMetres: (h['radiusMetres'] as num?)?.toInt() ?? 500,
          ),
        )
        .toList();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Khu vực nguy hiểm',
        showBackButton: true,
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.borderSubtle)),
          ),
          child: AppButton(
            text: 'Báo khu vực nguy hiểm mới',
            icon: Icons.warning_amber_rounded,
            variant: AppButtonVariant.danger,
            onPressed: () async {
              final reported = await showHazardReportSheet(
                context,
                initialProvince: widget.province,
              );
              if (reported && mounted) await _load();
            },
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          controller: _scrollCtrl,
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading) const LinearProgressIndicator(),
            VietnamMapWidget(
              height: 240,
              centerLat: bounds?.centerLat ?? 16.0,
              centerLon: bounds?.centerLon ?? 107.5,
              zoom: 9.5,
              showHazardLegend: true,
              hazards: mapPoints,
            ),
            const SizedBox(height: 12),
            Text(
              '${widget.province} • ${_totalRemote ?? _hazards.length} điểm nguy hiểm',
              style: AppTypography.sectionTitle,
            ),
            const SizedBox(height: 8),
            if (_hazards.isEmpty)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Text(
                  'Chưa có điểm nguy hiểm nào tại ${widget.province}.',
                  style: AppTypography.secondary,
                ),
              ),
            ...() {
              final safePage = clampPage(_currentPage, _hazards.length);
              final pageHazards = paginateSlice(_hazards, safePage);
              final hasNext = hasNextPagedItem(
                safePage,
                _hazards.length,
                hasRemoteMore: _online && _nextCursor != null,
              );
              return [
                for (final h in pageHazards) _hazardCard(h),
                PaginationBar(
                  currentPage: safePage,
                  currentCount: pageHazards.length,
                  totalCount: _totalRemote,
                  hasPrevious: safePage > 1,
                  hasNext: hasNext,
                  loading: _loadingMore,
                  onPrevious: () {
                    setState(() => _currentPage = safePage - 1);
                    _scrollToTop();
                  },
                  onNext: () => _goNextPage(safePage),
                ),
              ];
            }(),
          ],
        ),
      ),
    );
  }

  Widget _hazardCard(Map<String, dynamic> h) {
    final severity = (h['severity'] ?? 'danger').toString();
    final isDanger = severity == 'danger';
    final isLocal = h['localOnly'] == true;
    final evidenceIds = (h['evidenceIds'] as List? ?? [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final localPhotos = (h['localPhotosBase64'] as List? ?? [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final lat = (h['latitude'] as num?)?.toDouble();
    final lon = (h['longitude'] as num?)?.toDouble();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isDanger
                      ? AppColors.dangerContainer
                      : AppColors.warningContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isDanger
                      ? 'Nguy hiểm cao'
                      : severity == 'severe'
                      ? 'Ngập nặng'
                      : 'Ngập cục bộ',
                  style: AppTypography.secondary.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDanger ? AppColors.danger : AppColors.warning,
                  ),
                ),
              ),
              if (isLocal)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.warningContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'Chờ đồng bộ',
                    style: AppTypography.secondary.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.warning,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            (h['title'] ?? 'Khu vực nguy hiểm').toString(),
            style: AppTypography.cardTitle,
          ),
          const SizedBox(height: 4),
          if (lat != null && lon != null)
            Text(
              'GPS: ${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}'
              '${h['updatedAt'] != null ? ' • ${formatTimestamp(h['updatedAt']?.toString())}' : ''}',
              style: AppTypography.secondary,
            ),
          if (evidenceIds.isNotEmpty || localPhotos.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final evId in evidenceIds)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: RemoteEvidencePreview(id: evId),
                  ),
                for (final b64 in localPhotos)
                  Builder(
                    builder: (_) {
                      final bytes = base64Decode(b64);
                      return InkWell(
                        onTap: () => _openLocalPhoto(bytes),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            bytes,
                            width: 80,
                            height: 80,
                            fit: BoxFit.cover,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
