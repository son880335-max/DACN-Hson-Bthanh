import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_presentation.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/auth_guard.dart';
import '../../../core/widgets/notices_dialog.dart';
import '../../../core/widgets/sync_status.dart';
import '../../auth/screens/a02_citizen_login_screen.dart';
import 'c02_emergency_sos_screen.dart';
import 'c02_request_wizard_step1_screen.dart';
import 'c08_request_detail_waiting_screen.dart';
import 'c15_sms_request_screen.dart';

class C01HomeScreen extends StatelessWidget {
  const C01HomeScreen({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reliefRepository,
    builder: (context, _) => _page(context),
  );

  Future<void> _onRefresh() async {
    if (!reliefRepository.signedIn) return;
    await reliefRepository.refresh();
  }

  Widget _page(BuildContext context) {
    final unreadCount = reliefRepository.notices
        .where((n) => n['read'] != true)
        .length;
    final signedIn = reliefRepository.signedIn;
    final displayName =
        (reliefRepository.account?['displayName'] ?? '').toString().trim();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Cứu trợ lũ lụt',
        showBackButton: false,
        actions: [
          if (!signedIn)
            TextButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const A02CitizenLoginScreen(
                      returnResultOnSuccess: true,
                      allowRoleSwitch: true,
                    ),
                  ),
                );
              },
              child: const Text('Đăng nhập'),
            ),
          IconButton(
            tooltip: 'Thông báo yêu cầu',
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(
                  Icons.notifications_none,
                  size: 26,
                  color: AppColors.textPrimary,
                ),
                if (signedIn && unreadCount > 0)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        color: AppColors.danger,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$unreadCount',
                        style: AppTypography.button.copyWith(
                          fontSize: 10,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            onPressed: () async {
              if (!await ensureCitizenSignedIn(
                context,
                reason:
                    'Đăng nhập để xem thông báo tiến độ yêu cầu và cảnh báo lũ.',
              )) {
                return;
              }
              if (!context.mounted) return;
              await showNotices(context);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _onRefresh,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (signedIn) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppColors.primary, AppColors.primaryDark],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        'Xin chào, ${displayName.isEmpty ? 'Người dân' : displayName}',
                        style: AppTypography.cardTitle.copyWith(
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // 1) Khối Báo cáo khẩn cấp (SOS) nổi bật
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF5F5),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xFFFCA5A5),
                        width: 1.2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.emergency_share_outlined,
                              size: 18,
                              color: AppColors.danger,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Tình huống nguy hiểm',
                                style: AppTypography.secondaryMedium.copyWith(
                                  fontSize: 14,
                                  color: AppColors.danger,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.dangerContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Ưu tiên nhanh',
                                style: AppTypography.secondaryMedium.copyWith(
                                  fontSize: 12,
                                  color: AppColors.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        AppButton(
                          text: 'Báo cáo khẩn cấp (SOS)',
                          icon: Icons.sos,
                          type: AppButtonType.dangerSolid,
                          minHeight: 56,
                          onPressed: () => _handleCreateRequest(
                            context,
                            emergency: true,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Dùng khi gặp nguy hiểm cần cứu hộ ngay.',
                          style: AppTypography.secondary.copyWith(
                            fontSize: 13,
                            color: const Color(0xFF991B1B),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // 2) Khối Gửi yêu cầu hỗ trợ thường
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppButton(
                          text: 'Gửi yêu cầu hỗ trợ',
                          icon: Icons.volunteer_activism_outlined,
                          minHeight: 52,
                          onPressed: () => _handleCreateRequest(
                            context,
                            emergency: false,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Cần lương thực, nước sạch, thuốc men hoặc hỗ trợ di dời.',
                          style: AppTypography.secondary.copyWith(fontSize: 13),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // 3) Thanh dự phòng khi mất mạng (SMS)
                  Material(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const C15SmsRequestScreen(),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.sms_outlined,
                                size: 20,
                                color: AppColors.primaryDark,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Mất mạng? Gửi tin nhắn SMS cứu trợ',
                                style: AppTypography.secondaryMedium.copyWith(
                                  fontSize: 14,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right,
                              color: AppColors.primaryDark,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  const SyncStatus(),

                  if (reliefRepository.draft != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.edit_note,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Bản nháp chưa gửi',
                                  style: AppTypography.cardTitle.copyWith(
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  'Đã lưu trên thiết bị',
                                  style: AppTypography.secondary.copyWith(
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const C02RequestWizardStep1Screen(
                                        isDraft: true,
                                      ),
                                ),
                              );
                            },
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                              foregroundColor: AppColors.primary,
                            ),
                            child: const Text('Tiếp tục'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _hasActiveRequest() => reliefRepository.active != null;

  Future<void> _handleCreateRequest(
    BuildContext context, {
    required bool emergency,
  }) async {
    final signedIn = await ensureCitizenSignedIn(
      context,
      reason: emergency
          ? 'Đăng nhập hoặc đăng ký để gửi báo cáo khẩn cấp kèm số điện thoại liên lạc.'
          : 'Đăng nhập hoặc đăng ký tài khoản để gửi yêu cầu hỗ trợ.',
    );
    if (!signedIn || !context.mounted) return;
    if (reliefRepository.operations.any((o) => o['kind'] != 'evidence')) {
      showFailure(
        context,
        'Còn thao tác đang chờ máy chủ xác nhận. Hãy xem trạng thái gửi.',
      );
      return;
    }
    final activeRequestId = reliefRepository.active?['id'] ?? '';

    if (_hasActiveRequest()) {
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: AppColors.warning,
                size: 28,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đang có yêu cầu chưa xong',
                  style: AppTypography.cardTitle,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bạn đang có yêu cầu ${shortRequestId(activeRequestId)} chưa hoàn thành.',
                style: AppTypography.bodyMedium.copyWith(
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Mỗi tài khoản chỉ gửi được một yêu cầu đang mở tại cùng thời điểm. Khi chưa có đội tiếp nhận, bạn có thể chỉnh sửa trực tiếp yêu cầu này.',
                style: AppTypography.secondary,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Đóng'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => C08RequestDetailWaitingScreen(
                      requestId: activeRequestId,
                      initialStatus: stageStatus(
                        (reliefRepository.active?['stage'] ?? 'waiting')
                            .toString(),
                      ),
                      title: (reliefRepository.active?['types'] as List? ?? [])
                          .join(', '),
                      address:
                          reliefRepository.active?['address']?.toString(),
                      people:
                          (reliefRepository.active?['people'] as num?)?.toInt(),
                      urgency:
                          reliefRepository.active?['urgency']?.toString(),
                    ),
                  ),
                );
              },
              child: const Text('Xem yêu cầu hiện tại'),
            ),
          ],
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => emergency
            ? const C02EmergencySosScreen()
            : const C02RequestWizardStep1Screen(),
      ),
    );
  }
}
