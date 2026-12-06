import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_presentation.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/auth_guard.dart';
import '../../../core/widgets/notices_dialog.dart';
import '../../../core/widgets/status_chip.dart';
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
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header chào gọn gàng
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              signedIn
                                  ? 'Xin chào, ${displayName.isEmpty ? 'Người dân' : displayName}'
                                  : 'Hỗ trợ cứu nạn & nhu yếu phẩm',
                              style: AppTypography.cardTitle,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              signedIn
                                  ? 'Bạn có thể gửi báo cáo khẩn cấp hoặc theo dõi tiến độ cứu trợ bên dưới.'
                                  : 'Gửi yêu cầu cứu hộ nhanh và theo dõi lực lượng hỗ trợ quanh khu vực.',
                              style: AppTypography.secondary,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.shield_outlined,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                // 1) Nút Báo cáo khẩn cấp (SOS)
                AppButton(
                  text: 'Báo cáo khẩn cấp (SOS)',
                  icon: Icons.sos,
                  type: AppButtonType.dangerSolid,
                  minHeight: 58,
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

                const SizedBox(height: 16),

                // 2) Nút Gửi yêu cầu hỗ trợ
                AppButton(
                  text: 'Gửi yêu cầu hỗ trợ',
                  icon: Icons.volunteer_activism_outlined,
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

                const SizedBox(height: 12),

                // 3) Lối tắt SMS gọn 1 dòng bên dưới
                Center(
                  child: TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const C15SmsRequestScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.sms_outlined, size: 18),
                    label: const Text('Mất mạng? Gửi tin nhắn SMS cứu trợ'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primaryDark,
                      minimumSize: const Size(48, 44),
                    ),
                  ),
                ),

                const SizedBox(height: 12),

                const SyncStatus(),

                // Yêu cầu đang xử lý
                if (reliefRepository.active != null)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    children: [
                                      Text(
                                        'Yêu cầu #${shortRequestId(reliefRepository.active?['id'] ?? '')}',
                                        style: AppTypography.cardTitle,
                                      ),
                                      if (reliefRepository.active?['isEmergency'] ==
                                              true ||
                                          reliefRepository
                                                  .active?['data']?['isEmergency'] ==
                                              true)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFDC2626),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: const Text(
                                            'SOS KHẨN CẤP',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.surfaceContainerLow,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          formatTimestamp(
                                            reliefRepository
                                                .active?['createdAt'],
                                          ),
                                          style: AppTypography.secondary
                                              .copyWith(fontSize: 13),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.location_on,
                                        size: 16,
                                        color: AppColors.textMuted,
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          reliefRepository.active?['address'] ??
                                              '',
                                          style: AppTypography.secondary,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            StatusChip(
                              status: stageStatus(
                                reliefRepository.active?['stage'] ?? 'waiting',
                              ),
                            ),
                          ],
                        ),
                        const Divider(
                          height: 24,
                          color: AppColors.borderSubtle,
                        ),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Nội dung yêu cầu:',
                                style: AppTypography.bodyMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${reliefRepository.active?['people']} người cần hỗ trợ: ${(reliefRepository.active?['types'] as List? ?? []).join(', ')}',
                                style: AppTypography.body,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Đang chờ đội cứu hộ tiếp nhận',
                                style: AppTypography.secondary.copyWith(
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        C08RequestDetailWaitingScreen(
                                          requestId:
                                              reliefRepository.active!['id'],
                                        ),
                                  ),
                                );
                              },
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              child: Text(
                                'Xem chi tiết',
                                style: AppTypography.secondaryMedium.copyWith(
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                const SizedBox(height: 14),

                // Bản nháp đã lưu
                if (reliefRepository.draft != null)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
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
                                  fontSize: 17,
                                ),
                              ),
                              Text(
                                'Đã lưu trên thiết bị',
                                style: AppTypography.secondary.copyWith(
                                  fontSize: 14,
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
                            minimumSize: const Size(48, 48),
                            foregroundColor: AppColors.primary,
                          ),
                          child: const Text('Tiếp tục'),
                        ),
                      ],
                    ),
                  ),
              ],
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
