import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'core/data/push_notification_service.dart';
import 'core/data/relief_repository.dart';
import 'features/citizen/screens/citizen_shell_screen.dart';
import 'features/rescue/screens/rescue_shell_screen.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_typography.dart';
import 'core/widgets/sign_out.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 32 * 1024 * 1024;
  await reliefRepository.initialize();
  await pushNotificationService.initialize();
  if (reliefRepository.signedIn) {
    reliefRepository.synchronizeInBackground();
    unawaited(pushNotificationService.syncToken());
  }
  runApp(const FloodReliefApp());
}

class FloodReliefApp extends StatelessWidget {
  const FloodReliefApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: 'Cứu trợ đồng bào lũ lụt',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: switch (reliefRepository.account?['role']) {
        'rescue' => const RescueShellScreen(),
        'admin' => const _AdminMovedToWebNoticeScreen(),
        _ => const CitizenShellScreen(),
      },
    );
  }
}

class _AdminMovedToWebNoticeScreen extends StatelessWidget {
  const _AdminMovedToWebNoticeScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.desktop_windows_outlined,
                    size: 56,
                    color: AppColors.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Cổng quản trị đã chuyển sang Web',
                    textAlign: TextAlign.center,
                    style: AppTypography.sectionTitle,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tài khoản Quản trị viên hiện sử dụng trên trình duyệt Web Admin. Vui lòng đăng xuất nếu muốn dùng vai trò Người dân hoặc Đội cứu hộ trên ứng dụng này.',
                    textAlign: TextAlign.center,
                    style: AppTypography.secondary,
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: () => signOut(context),
                    icon: const Icon(Icons.logout),
                    label: const Text('Đăng xuất'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
