import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_draft.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../citizen/screens/c13_flood_map_screen.dart';
import '../../dispatch/dispatch_screen.dart';
import 'm03_admin_requests_lookup_screen.dart';
import 'm20_admin_settings_screen.dart';

class M02AdminDashboardScreen extends StatefulWidget {
  const M02AdminDashboardScreen({super.key});

  @override
  State<M02AdminDashboardScreen> createState() =>
      _M02AdminDashboardScreenState();
}

class _M02AdminDashboardScreenState extends State<M02AdminDashboardScreen> {
  Json? _dashboard;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await reliefRepository.getAdminDashboard();
      if (!mounted) return;
      setState(() {
        _dashboard = data;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totals = (_dashboard?['totals'] as Json?) ?? {};
    final byUrgency = (_dashboard?['byUrgency'] as List? ?? []).cast<Json>();
    final byArea = (_dashboard?['byArea'] as List? ?? []).cast<Json>();
    final priorityQueue =
        (_dashboard?['priorityQueue'] as List? ?? []).cast<Json>();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Tổng quan cứu trợ',
        showBackButton: false,
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
          IconButton(
            tooltip: 'Bản đồ vùng ngập',
            icon: const Icon(Icons.map_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const C13FloodMapScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Cấu hình hệ thống',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const M20AdminSettingsScreen()),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_loading && _dashboard == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null && _dashboard == null) ...[
                  Text(_error!, style: AppTypography.body),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Thử lại'),
                  ),
                ] else ...[
                  if (_loading) const LinearProgressIndicator(),
                  Text('Tổng hợp trạng thái yêu cầu', style: AppTypography.sectionTitle),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _buildKpiCard(
                          title: 'Đang chờ nhận',
                          value: '${totals['waiting'] ?? 0}',
                          sub: (totals['emergencyOpen'] ?? 0) > 0
                              ? 'SOS khẩn cấp: ${totals['emergencyOpen']} • Chờ duyệt: ${totals['pendingVerification'] ?? 0}'
                              : 'Chờ xác minh: ${totals['pendingVerification'] ?? 0} • Bổ sung: ${totals['needsInfo'] ?? 0}',
                          color: AppColors.danger,
                          bgColor: AppColors.dangerContainer,
                          icon: Icons.priority_high,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildKpiCard(
                          title: 'Đang cứu hộ',
                          value: '${totals['active'] ?? 0}',
                          sub:
                              'Đã nhận: ${totals['accepted'] ?? 0} • Đi: ${totals['travelling'] ?? 0} • Đến nơi: ${totals['arrived'] ?? 0}',
                          color: AppColors.primary,
                          bgColor: AppColors.primaryContainer,
                          icon: Icons.directions_boat,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _buildKpiCard(
                          title: 'Đã hoàn thành',
                          value: '${totals['completed'] ?? 0}',
                          sub: 'Tổng số yêu cầu: ${totals['totalRequests'] ?? 0}',
                          color: AppColors.success,
                          bgColor: AppColors.successContainer,
                          icon: Icons.check_circle_outline,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildKpiCard(
                          title: 'Đội cứu hộ',
                          value: '${totals['approvedTeams'] ?? 0}',
                          sub: 'Chờ duyệt: ${totals['pendingTeams'] ?? 0}',
                          color: AppColors.primaryDark,
                          bgColor: AppColors.surfaceContainerLow,
                          icon: Icons.groups,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  if (byUrgency.isNotEmpty) ...[
                    Text('Theo mức độ khẩn cấp', style: AppTypography.sectionTitle),
                    const SizedBox(height: 10),
                    _sectionCard(
                      child: Column(
                        children: [
                          for (var i = 0; i < byUrgency.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 16, color: AppColors.borderSubtle),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    byUrgency[i]['urgency'].toString(),
                                    style: AppTypography.bodyMedium,
                                  ),
                                ),
                                Text(
                                  'Mở: ${byUrgency[i]['openCount']} / Tổng: ${byUrgency[i]['total']}',
                                  style: AppTypography.secondaryMedium,
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  if (byArea.isNotEmpty) ...[
                    Text('Theo khu vực', style: AppTypography.sectionTitle),
                    const SizedBox(height: 10),
                    _sectionCard(
                      child: Column(
                        children: [
                          for (var i = 0; i < byArea.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 16, color: AppColors.borderSubtle),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    byArea[i]['area'].toString(),
                                    style: AppTypography.bodyMedium,
                                  ),
                                ),
                                Text(
                                  'Mở: ${byArea[i]['openCount']} • Xong: ${byArea[i]['completedCount']}',
                                  style: AppTypography.secondaryMedium,
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Ưu tiên điều phối (${priorityQueue.length})',
                          style: AppTypography.sectionTitle,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const M03AdminRequestsLookupScreen(),
                            ),
                          );
                        },
                        child: Text(
                          'Xem tất cả',
                          style: AppTypography.button.copyWith(
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (priorityQueue.isEmpty)
                    _sectionCard(
                      child: Text(
                        'Hiện không có yêu cầu mở cần điều phối.',
                        style: AppTypography.secondary,
                      ),
                    )
                  else
                    for (final item in priorityQueue) ...[
                      _buildUrgentItem(context, item),
                      const SizedBox(height: 10),
                    ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionCard({required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: child,
      );

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String sub,
    required Color color,
    required Color bgColor,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.secondaryMedium.copyWith(color: color),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(icon, color: color, size: 22),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: AppTypography.pageTitle.copyWith(color: color, fontSize: 30),
          ),
          const SizedBox(height: 4),
          Text(sub, style: AppTypography.secondary.copyWith(fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildUrgentItem(BuildContext context, Json item) {
    final types = (item['types'] as List? ?? []).join(', ');
    final status = (item['status'] ?? 'waiting').toString();
    final isEmergency =
        item['isEmergency'] == true || item['data']?['isEmergency'] == true;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isEmergency ? const Color(0xFFDC2626) : AppColors.borderSubtle,
          width: isEmergency ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isEmergency) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sos, size: 14, color: Colors.white),
                  SizedBox(width: 4),
                  Text(
                    'SOS KHẨN CẤP',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  '${item['urgency']} · ${item['people']} người',
                  style: AppTypography.cardTitle.copyWith(
                    color: item['urgency'] == 'Khẩn cấp'
                        ? AppColors.danger
                        : AppColors.primaryDark,
                  ),
                ),
              ),
              Text(
                statuses[status] ?? status,
                style: AppTypography.secondaryMedium,
              ),
            ],
          ),
          if (types.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(types, style: AppTypography.bodyMedium),
          ],
          if ((item['region'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item['region'].toString(),
              style: AppTypography.secondary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (item['teamName'] != null) ...[
            const SizedBox(height: 4),
            Text('Đội phụ trách: ${item['teamName']}', style: AppTypography.secondary),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DispatchDetail(
                      item: item,
                      mode: 'admin',
                    ),
                  ),
                );
                if (mounted) _load();
              },
              child: const Text('Xem và điều phối'),
            ),
          ),
        ],
      ),
    );
  }
}
