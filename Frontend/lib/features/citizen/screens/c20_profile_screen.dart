import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../auth/screens/a01_role_selection_screen.dart';
import '../../auth/screens/a06_change_password_screen.dart';
import 'c21_data_privacy_screen.dart';

class C20ProfileScreen extends StatefulWidget {
  const C20ProfileScreen({super.key});

  @override
  State<C20ProfileScreen> createState() => _C20ProfileScreenState();
}

class _C20ProfileScreenState extends State<C20ProfileScreen> {
  bool _floodAlertsEnabled = true;
  bool _smsFallbackEnabled = true;

  @override
  void initState() {
    super.initState();
    reliefRepository.addListener(_onRepoChanged);
  }

  @override
  void dispose() {
    reliefRepository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() {
    if (mounted) setState(() {});
  }

  void _showEditNameDialog() {
    final controller = TextEditingController(
      text: reliefRepository.account?['displayName'] ?? '',
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Đổi tên hiển thị', style: AppTypography.cardTitle),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Nhập tên hiển thị mới (2-80 ký tự)',
            labelText: 'Họ và tên',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Hủy',
              style: AppTypography.button.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.onPrimary,
            ),
            onPressed: () async {
              final newName = controller.text.trim();
              if (newName.length < 2 || newName.length > 80) {
                showFailure(ctx, 'Tên hiển thị phải từ 2 đến 80 ký tự.');
                return;
              }
              try {
                await reliefRepository.updateProfile(newName);
                if (!mounted || !ctx.mounted) return;
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Đã cập nhật tên hiển thị thành công.'),
                    backgroundColor: AppColors.primary,
                  ),
                );
              } on ApiFailure catch (e) {
                if (ctx.mounted) showFailure(ctx, e.message);
              } catch (_) {
                if (ctx.mounted) showFailure(ctx, 'Cập nhật tên không thành công.');
              }
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }

  void _logout() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Đăng xuất', style: AppTypography.cardTitle),
        content: Text('Bạn muốn đăng xuất?', style: AppTypography.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'Hủy',
              style: AppTypography.button.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: AppColors.onDanger,
            ),
            onPressed: () async {
              await reliefRepository.logout();
              if (!mounted || !ctx.mounted) return;
              Navigator.of(ctx).pop();
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const A01RoleSelectionScreen(),
                ),
                (route) => false,
              );
            },
            child: const Text('Đăng xuất'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: const AppHeader(
        title: 'Tài khoản cá nhân',
        showBackButton: false,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // User Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(
                        color: AppColors.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: Text(
                          'AN',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  reliefRepository.account?['displayName'] ??
                                      'Khách',
                                  style: AppTypography.cardTitle,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.edit_outlined,
                                  size: 20,
                                  color: AppColors.primary,
                                ),
                                tooltip: 'Sửa tên hiển thị',
                                onPressed: _showEditNameDialog,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            reliefRepository.account?['phone'] ??
                                'Chưa đăng nhập',
                            style: AppTypography.secondaryMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Thông tin tài khoản đã đăng nhập',
                            style: AppTypography.secondary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Settings Group 1
              Text(
                'Thông báo và cảnh báo lũ',
                style: AppTypography.sectionTitle,
              ),
              const SizedBox(height: 12),
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    SwitchListTile(
                      title: Text(
                        'Nhận cảnh báo mực nước lũ',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Thông báo khi có báo động lũ cấp 2, cấp 3 trên sông',
                        style: AppTypography.secondary,
                      ),
                      value: _floodAlertsEnabled,
                      activeColor: AppColors.primary,
                      onChanged: (val) =>
                          setState(() => _floodAlertsEnabled = val),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    SwitchListTile(
                      title: Text(
                        'Tự động chuyển chế độ SMS',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Chưa hỗ trợ tự gửi tin nhắn khi mất mạng',
                        style: AppTypography.secondary,
                      ),
                      value: _smsFallbackEnabled,
                      activeColor: AppColors.primary,
                      onChanged: (val) =>
                          setState(() => _smsFallbackEnabled = val),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Settings Group 2: Account actions
              Text('Hỗ trợ và thông tin', style: AppTypography.sectionTitle),
              const SizedBox(height: 12),
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(
                        Icons.help_outline,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        'Hướng dẫn kỹ năng an toàn mùa lũ',
                        style: AppTypography.bodyMedium,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Hướng dẫn an toàn chưa có sẵn trong ứng dụng.',
                            ),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    ListTile(
                      leading: const Icon(
                        Icons.privacy_tip_outlined,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        'Thông tin sử dụng dữ liệu',
                        style: AppTypography.bodyMedium,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const C21DataPrivacyScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    ListTile(
                      leading: const Icon(
                        Icons.lock_outline,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        'Đổi mật khẩu',
                        style: AppTypography.bodyMedium,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const A06ChangePasswordScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    ListTile(
                      leading: const Icon(
                        Icons.logout,
                        color: AppColors.danger,
                      ),
                      title: Text(
                        'Đăng xuất',
                        style: AppTypography.bodyMedium.copyWith(
                          color: AppColors.danger,
                        ),
                      ),
                      onTap: _logout,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),

              // Version footer
              Center(
                child: Column(
                  children: [
                    Text(
                      'Ứng dụng Cứu trợ đồng bào lũ lụt',
                      style: AppTypography.secondaryMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Phiên bản 1.0.0',
                      style: AppTypography.secondary.copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
