import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_presentation.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/vietnam_map_widget.dart';

class C10TrackRescueScreen extends StatefulWidget {
  final String requestId;

  const C10TrackRescueScreen({super.key, required this.requestId});

  @override
  State<C10TrackRescueScreen> createState() => _C10TrackRescueScreenState();
}

class _C10TrackRescueScreenState extends State<C10TrackRescueScreen> {
  Map<String, dynamic>? _detail;
  bool _loading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final d = await reliefRepository.dispatchDetail(widget.requestId);
      if (!mounted) return;
      setState(() => _detail = d);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _progressStep(String status) => switch (status) {
    'waiting' => 0,
    'accepted' => 1,
    'travelling' => 2,
    'arrived' => 3,
    'completed' => 4,
    _ => 0,
  };

  Color _statusColor(String status) => switch (status) {
    'completed' => AppColors.success,
    'arrived' || 'travelling' || 'accepted' => AppColors.primary,
    'cancelled' || 'invalid' => AppColors.danger,
    _ => Colors.orange.shade800,
  };

  @override
  Widget build(BuildContext context) {
    final loc = _detail?['location'] as Map?;
    final lat = (loc?['latitude'] as num?)?.toDouble();
    final lon = (loc?['longitude'] as num?)?.toDouble();
    final status = (_detail?['status'] ?? 'waiting').toString();
    final statusText = dispatchStatusLabel(status);
    final statusColor = _statusColor(status);
    final teamName = _detail?['teamName']?.toString();
    final address = (_detail?['data']?['address'] ?? '').toString().trim();
    final updatedAt = _detail?['updatedAt']?.toString();
    final rawEvents = (_detail?['events'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final currentStep = _progressStep(status);
    const steps = ['Chờ nhận', 'Tiếp nhận', 'Đang đến', 'Đã tới nơi'];

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Theo dõi cứu trợ',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
        actions: [
          IconButton(
            tooltip: 'Tải lại tiến độ',
            onPressed: _loading ? null : _load,
            icon: _loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, color: AppColors.primary),
          ),
        ],
      ),
      body: SafeArea(
        child: _loading && _detail == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_loadFailed)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.warningContainer,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.warningBorder),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Chưa cập nhật được dữ liệu mới nhất. Kéo xuống hoặc bấm tải lại khi có mạng.',
                                  style: AppTypography.secondary,
                                ),
                              ),
                              TextButton(
                                onPressed: _load,
                                child: const Text('Thử lại'),
                              ),
                            ],
                          ),
                        ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.primary),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    teamName != null && teamName.isNotEmpty
                                        ? 'Đội phụ trách: $teamName'
                                        : 'Đang chờ đội cứu hộ tiếp nhận',
                                    style: AppTypography.cardTitle.copyWith(
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: statusColor),
                                  ),
                                  child: Text(
                                    statusText,
                                    style: AppTypography.secondary.copyWith(
                                      color: statusColor,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (address.isNotEmpty)
                              Text(
                                'Địa điểm: $address',
                                style: AppTypography.body,
                              ),
                            if (updatedAt != null && updatedAt.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'Cập nhật gần nhất: ${formatTimestamp(updatedAt)}',
                                  style: AppTypography.secondary,
                                ),
                              ),
                            if (status != 'cancelled' && status != 'invalid') ...[
                              const SizedBox(height: 14),
                              Row(
                                children: List.generate(steps.length, (i) {
                                  final reached = currentStep >= i;
                                  return Expanded(
                                    child: Column(
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Container(
                                                height: 3,
                                                color: i == 0
                                                    ? Colors.transparent
                                                    : (currentStep >= i
                                                          ? AppColors.primary
                                                          : AppColors.borderSubtle),
                                              ),
                                            ),
                                            CircleAvatar(
                                              radius: 10,
                                              backgroundColor: reached
                                                  ? AppColors.primary
                                                  : AppColors.borderSubtle,
                                              child: Icon(
                                                reached
                                                    ? Icons.check
                                                    : Icons.circle,
                                                size: reached ? 12 : 6,
                                                color: Colors.white,
                                              ),
                                            ),
                                            Expanded(
                                              child: Container(
                                                height: 3,
                                                color: i == steps.length - 1
                                                    ? Colors.transparent
                                                    : (currentStep > i
                                                          ? AppColors.primary
                                                          : AppColors.borderSubtle),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          steps[i],
                                          textAlign: TextAlign.center,
                                          style: AppTypography.secondary.copyWith(
                                            fontSize: 11,
                                            fontWeight: reached
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: reached
                                                ? AppColors.primaryDark
                                                : AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      VietnamMapWidget(
                        height: 300,
                        centerLat: lat ?? 16.0,
                        centerLon: lon ?? 107.5,
                        zoom: lat != null ? 14.0 : 5.5,
                        markers: [
                          if (lat != null && lon != null)
                            MapMarkerPoint(
                              id: 'request-loc',
                              latitude: lat,
                              longitude: lon,
                              label: 'Vị trí yêu cầu của bạn',
                              colorHex: '#DC2626',
                              radius: 10,
                            ),
                        ],
                      ),
                      if (rawEvents.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Diễn biến cứu trợ',
                          style: AppTypography.cardTitle,
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            children: [
                              for (var i = 0; i < rawEvents.length; i++) ...[
                                if (i > 0) const Divider(height: 16),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(
                                      Icons.timeline,
                                      size: 18,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            dispatchEventLabel(
                                              (rawEvents[i]['action'] ?? '')
                                                  .toString(),
                                            ),
                                            style: AppTypography.bodyMedium,
                                          ),
                                          Text(
                                            formatTimestamp(
                                              rawEvents[i]['at']?.toString(),
                                            ),
                                            style: AppTypography.secondary,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
