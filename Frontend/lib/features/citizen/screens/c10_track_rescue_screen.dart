import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await reliefRepository.dispatchDetail(widget.requestId);
      if (!mounted) return;
      setState(() => _detail = d);
    } catch (_) {
      // Keep screen stable if offline.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = _detail?['location'] as Map?;
    final lat = (loc?['latitude'] as num?)?.toDouble();
    final lon = (loc?['longitude'] as num?)?.toDouble();
    final status = (_detail?['status'] ?? 'waiting').toString();
    final teamName = _detail?['teamName']?.toString();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Theo dõi cứu trợ',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                          Text(
                            teamName != null
                                ? 'Đội phụ trách: $teamName'
                                : 'Đang chờ đội tiếp nhận',
                            style: AppTypography.cardTitle.copyWith(
                              color: AppColors.primaryDark,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Trạng thái hiện tại: $status',
                            style: AppTypography.body,
                          ),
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
                  ],
                ),
              ),
      ),
    );
  }
}
