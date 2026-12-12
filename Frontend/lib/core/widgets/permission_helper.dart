import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../theme/app_colors.dart';

/// Kết quả kiểm tra/xin quyền thiết bị theo chuẩn Android & Google Play
/// (Just-in-time + Rationale + openAppSettings khi bị từ chối vĩnh viễn).
enum PermissionOutcome {
  granted,
  denied,
  permanentlyDenied,
  serviceDisabled,
}

class PermissionHelper {
  const PermissionHelper._();

  /// Hiển thị hộp thoại hướng dẫn người dùng mở Cài đặt ứng dụng để cấp quyền.
  static Future<void> showOpenSettingsDialog(
    BuildContext context, {
    required String title,
    required String message,
    bool openLocationServiceSettings = false,
  }) async {
    if (!context.mounted) return;
    final shouldOpen = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Để sau'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              openLocationServiceSettings ? 'Mở cài đặt vị trí' : 'Mở Cài đặt',
            ),
          ),
        ],
      ),
    );
    if (shouldOpen == true) {
      if (openLocationServiceSettings) {
        await Geolocator.openLocationSettings();
      } else {
        await openAppSettings();
      }
    }
  }

  /// Kiểm tra & xin quyền vị trí (GPS).
  ///
  /// - Nếu [interactive] = false (ví dụ tự động lấy GPS khi vừa mở màn hình):
  ///   chỉ trả về [PermissionOutcome.granted] khi dịch vụ GPS đã bật và quyền
  ///   đã được cấp trước đó; không bật hộp thoại làm phiền người dùng.
  /// - Nếu [interactive] = true (khi người dùng chủ động bấm nút lấy GPS):
  ///   hướng dẫn bật GPS nếu dịch vụ tắt, xin quyền just-in-time, và hiện
  ///   hộp thoại mở Cài đặt nếu bị từ chối vĩnh viễn.
  static Future<PermissionOutcome> ensureLocationPermission(
    BuildContext context, {
    required String rationale,
    bool interactive = true,
  }) async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (interactive && context.mounted) {
        await showOpenSettingsDialog(
          context,
          title: 'Dịch vụ định vị đang tắt',
          message:
              '$rationale\n\nHãy bật Dịch vụ vị trí (GPS) trên thiết bị để tiếp tục.',
          openLocationServiceSettings: true,
        );
      }
      return PermissionOutcome.serviceDisabled;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always) {
      return PermissionOutcome.granted;
    }

    if (!interactive) {
      return permission == LocationPermission.deniedForever
          ? PermissionOutcome.permanentlyDenied
          : PermissionOutcome.denied;
    }

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always) {
      return PermissionOutcome.granted;
    }

    if (permission == LocationPermission.deniedForever) {
      if (context.mounted) {
        await showOpenSettingsDialog(
          context,
          title: 'Cần quyền truy cập vị trí',
          message:
              '$rationale\n\nBạn đã từ chối vĩnh viễn quyền vị trí. Hãy mở Cài đặt ứng dụng và bật quyền Vị trí.',
        );
      }
      return PermissionOutcome.permanentlyDenied;
    }

    return PermissionOutcome.denied;
  }

  /// Kiểm tra & xin quyền Camera theo chuẩn Just-in-time + Mở Cài đặt.
  static Future<PermissionOutcome> ensureCameraPermission(
    BuildContext context, {
    required String rationale,
  }) async {
    if (kIsWeb) return PermissionOutcome.granted;
    final status = await Permission.camera.request();
    if (status.isGranted || status.isLimited) {
      return PermissionOutcome.granted;
    }
    if (status.isPermanentlyDenied || status.isRestricted) {
      if (context.mounted) {
        await showOpenSettingsDialog(
          context,
          title: 'Cần quyền máy ảnh',
          message:
              '$rationale\n\nBạn đã tắt quyền máy ảnh cho ứng dụng. Hãy mở Cài đặt để bật lại quyền Máy ảnh.',
        );
      }
      return PermissionOutcome.permanentlyDenied;
    }
    return PermissionOutcome.denied;
  }

  /// Xin quyền Thông báo (Android 13+ / iOS) theo chuẩn Just-in-time.
  static Future<PermissionOutcome> ensureNotificationPermission(
    BuildContext context, {
    String rationale =
        'Bật quyền thông báo để nhận cập nhật ngay khi đội cứu hộ tiếp nhận hoặc có cảnh báo lũ mới.',
  }) async {
    if (kIsWeb) return PermissionOutcome.denied;
    final status = await Permission.notification.request();
    if (status.isGranted || status.isProvisional) {
      return PermissionOutcome.granted;
    }
    if (status.isPermanentlyDenied || status.isRestricted) {
      if (context.mounted) {
        await showOpenSettingsDialog(
          context,
          title: 'Bật thông báo trong Cài đặt',
          message:
              '$rationale\n\nQuyền thông báo đang bị tắt trên thiết bị. Hãy mở Cài đặt ứng dụng để bật lại.',
        );
      }
      return PermissionOutcome.permanentlyDenied;
    }
    return PermissionOutcome.denied;
  }
}
