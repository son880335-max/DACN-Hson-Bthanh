import 'package:flutter/material.dart';

import '../../features/auth/screens/a02_citizen_login_screen.dart';
import '../../features/auth/screens/a03_citizen_register_screen.dart';
import '../data/relief_repository.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Đảm bảo người dùng đã đăng nhập với vai trò Người dân (`citizen`).
/// Nếu đang ở chế độ Khách, hiển thị hộp thoại mời Đăng nhập hoặc Đăng ký
/// và trả về `true` ngay sau khi người dùng hoàn tất đăng nhập để tiếp tục thao tác.
Future<bool> ensureCitizenSignedIn(
  BuildContext context, {
  String? reason,
}) async {
  if (reliefRepository.signedIn &&
      reliefRepository.account?['role'] == 'citizen') {
    return true;
  }

  final choice = await showDialog<String>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Icon(Icons.lock_person_outlined, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Cần đăng nhập tài khoản', style: AppTypography.cardTitle),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            reason ??
                'Vui lòng đăng nhập hoặc đăng ký tài khoản Người dân để thực hiện thao tác này.',
            style: AppTypography.body,
          ),
          const SizedBox(height: 8),
          Text(
            'Ở chế độ Khách, bạn có thể xem bản đồ cảnh báo ngập lụt, hướng dẫn an toàn và đường dây nóng 112/114. Các thao tác gửi yêu cầu hoặc quản lý dữ liệu cần định danh số điện thoại theo Luật Bảo vệ dữ liệu cá nhân 2025.',
            style: AppTypography.secondary.copyWith(fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: const Text('Để sau'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(dialogCtx).pop('register'),
          child: const Text('Đăng ký'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(dialogCtx).pop('login'),
          child: const Text('Đăng nhập'),
        ),
      ],
    ),
  );

  if (!context.mounted || choice == null) return false;

  if (choice == 'register') {
    final registeredPhone = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const A03CitizenRegisterScreen(
          returnResultOnSuccess: true,
        ),
      ),
    );
    if (!context.mounted) {
      return reliefRepository.signedIn &&
          reliefRepository.account?['role'] == 'citizen';
    }
    if (reliefRepository.signedIn &&
        reliefRepository.account?['role'] == 'citizen') {
      return true;
    }
    if (registeredPhone != null && registeredPhone.isNotEmpty) {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => A02CitizenLoginScreen(
            returnResultOnSuccess: true,
            initialPhone: registeredPhone,
          ),
        ),
      );
    }
  } else if (choice == 'login') {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const A02CitizenLoginScreen(
          returnResultOnSuccess: true,
        ),
      ),
    );
  }

  return reliefRepository.signedIn &&
      reliefRepository.account?['role'] == 'citizen';
}

