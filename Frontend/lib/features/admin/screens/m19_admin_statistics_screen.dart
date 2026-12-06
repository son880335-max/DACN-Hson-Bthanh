import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_draft.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sign_out.dart';
import '../../../core/widgets/sync_status.dart';

class M19AdminStatisticsScreen extends StatefulWidget {
  const M19AdminStatisticsScreen({super.key});

  @override
  State<M19AdminStatisticsScreen> createState() =>
      _M19AdminStatisticsScreenState();
}

class _M19AdminStatisticsScreenState extends State<M19AdminStatisticsScreen> {
  int? _days = 30;
  Json? _stats;
  String? _error;
  bool _loading = true;
  bool _exporting = false;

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
      final data = await reliefRepository.getAdminStatistics(days: _days);
      if (!mounted) return;
      setState(() => _stats = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportReport({bool emergencyOnly = false}) async {
    final format = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(
          emergencyOnly
              ? 'Chọn định dạng xuất báo cáo Khẩn cấp (SOS)'
              : 'Chọn định dạng xuất báo cáo',
        ),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'csv'),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('CSV (Mở bằng Excel, chuẩn UTF-8)'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'json'),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('JSON (Dữ liệu có cấu trúc)'),
            ),
          ),
        ],
      ),
    );
    if (format == null || !mounted) return;
    setState(() => _exporting = true);
    final String content;
    try {
      content = await reliefRepository.exportAdminReport(
        format: format,
        days: _days,
        emergencyOnly: emergencyOnly,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _exporting = false);
        showFailure(context, e);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
          title: Text(
            emergencyOnly
                ? 'Báo cáo SOS Khẩn cấp (${format.toUpperCase()})'
                : 'Báo cáo ${format.toUpperCase()}',
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: SelectableText(
                content.length > 4000
                    ? '${content.substring(0, 4000)}\n... (đã cắt bớt bản xem trước)'
                    : content,
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Đóng'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: content));
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Đã sao chép toàn bộ nội dung báo cáo.'),
                      backgroundColor: AppColors.primary,
                    ),
                  );
                }
              },
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Sao chép báo cáo'),
            ),
          ],
        ),
    );
  }

  String _formatMinutes(dynamic minutes) {
    if (minutes == null) return 'Chưa có dữ liệu';
    final value = (minutes as num).toDouble();
    if (value < 60) return '${value.toStringAsFixed(1)} phút';
    return '${(value / 60).toStringAsFixed(1)} giờ';
  }

  @override
  Widget build(BuildContext context) {
    final totals = (_stats?['totals'] as Json?) ?? {};
    final timings = (_stats?['timings'] as Json?) ?? {};
    final byType = (_stats?['byType'] as List? ?? []).cast<Json>();
    final byArea = (_stats?['byArea'] as List? ?? []).cast<Json>();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Thống kê cứu trợ',
        showBackButton: false,
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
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
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in <int?, String>{
                      7: '7 ngày',
                      30: '30 ngày',
                      90: '90 ngày',
                      null: 'Tất cả',
                    }.entries)
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: _days == entry.key,
                        onSelected: (_) {
                          setState(() => _days = entry.key);
                          _load();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                if (_loading && _stats == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_error != null && _stats == null) ...[
                  Text(_error!, style: AppTypography.body),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Thử lại'),
                  ),
                ] else ...[
                  if (_loading) const LinearProgressIndicator(),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [AppColors.primaryDark, AppColors.primary],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Số người đã tiếp cận (có ghi nhận)',
                          style: AppTypography.cardTitle.copyWith(
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${totals['recordedPeopleReached'] ?? 0} người',
                          style: AppTypography.pageTitle.copyWith(
                            color: Colors.white,
                            fontSize: 34,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Ghi nhận trên ${totals['recordedPeopleCases'] ?? 0} nhiệm vụ hoàn thành • Tổng người cần hỗ trợ: ${totals['requestedPeople'] ?? 0}',
                          style: AppTypography.secondary.copyWith(
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  Text('Hiệu quả xử lý nhiệm vụ', style: AppTypography.sectionTitle),
                  const SizedBox(height: 10),
                  _sectionCard(
                    child: Column(
                      children: [
                        _buildStatRow(
                          'Nhiệm vụ đã hoàn thành',
                          '${totals['completed'] ?? 0}',
                          'Người dân xác nhận đã nhận: ${totals['citizenConfirmedCount'] ?? 0}',
                        ),
                        const Divider(height: 16, color: AppColors.borderSubtle),
                        _buildStatRow(
                          'Yêu cầu chưa hoàn thành',
                          '${totals['incomplete'] ?? 0}',
                          'Đang chờ tiếp nhận hoặc đang cứu hộ',
                        ),
                        const Divider(height: 16, color: AppColors.borderSubtle),
                        _buildStatRow(
                          'Đã hủy / Không hợp lệ',
                          '${totals['cancelled'] ?? 0} / ${totals['invalid'] ?? 0}',
                          'Tổng yêu cầu trong kỳ: ${totals['totalRequests'] ?? 0}',
                        ),
                        const Divider(height: 16, color: AppColors.borderSubtle),
                        _buildStatRow(
                          'Thời gian tiếp nhận trung bình',
                          _formatMinutes(timings['avgAcceptMinutes']),
                          'Từ lúc gửi yêu cầu đến khi có đội nhận',
                        ),
                        const Divider(height: 16, color: AppColors.borderSubtle),
                        _buildStatRow(
                          'Thời gian hoàn thành trung bình',
                          _formatMinutes(timings['avgCompletionMinutes']),
                          'Từ lúc gửi yêu cầu đến khi hoàn thành',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  if (byType.isNotEmpty) ...[
                    Text('Nhu cầu cứu trợ theo loại', style: AppTypography.sectionTitle),
                    const SizedBox(height: 10),
                    _sectionCard(
                      child: Column(
                        children: [
                          for (var i = 0; i < byType.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 16, color: AppColors.borderSubtle),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    byType[i]['type'].toString(),
                                    style: AppTypography.bodyMedium,
                                  ),
                                ),
                                Text(
                                  '${byType[i]['total']} yêu cầu',
                                  style: AppTypography.cardTitle.copyWith(
                                    color: AppColors.primary,
                                  ),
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
                    Text('Phân bố theo khu vực', style: AppTypography.sectionTitle),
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
                                  'Xong: ${byArea[i]['completed']} • Mở: ${byArea[i]['pending']}',
                                  style: AppTypography.secondaryMedium.copyWith(
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ],

                AppButton(
                  text: 'Xuất báo cáo',
                  icon: Icons.file_download_outlined,
                  isLoading: _exporting,
                  onPressed: () => _exportReport(emergencyOnly: false),
                ),
                const SizedBox(height: 10),
                AppButton(
                  text: 'Xuất riêng báo cáo Khẩn cấp (SOS)',
                  icon: Icons.sos,
                  variant: AppButtonVariant.danger,
                  isLoading: _exporting,
                  onPressed: () => _exportReport(emergencyOnly: true),
                ),
                const SizedBox(height: 12),
                AppButton(
                  text: 'Đăng xuất',
                  variant: AppButtonVariant.secondary,
                  onPressed: () => signOut(context),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionCard({required Widget child}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: child,
      );

  Widget _buildStatRow(String name, String qty, String desc) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.analytics_outlined, color: AppColors.primary, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: AppTypography.bodyMedium),
              Text(desc, style: AppTypography.secondary.copyWith(fontSize: 12)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          qty,
          style: AppTypography.cardTitle.copyWith(color: AppColors.primary),
        ),
      ],
    );
  }
}
