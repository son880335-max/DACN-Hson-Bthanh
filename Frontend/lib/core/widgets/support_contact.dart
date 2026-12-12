import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

const String teamSupportEmail = 'son880335@gmail.com';

Future<void> showSupportEmailDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Liên hệ góp ý & Hỗ trợ kỹ thuật', style: AppTypography.cardTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mọi góp ý hoặc báo cáo sự cố kỹ thuật vui lòng gửi về địa chỉ email chính thức của đội ngũ phát triển:',
            style: AppTypography.body,
          ),
          const SizedBox(height: 10),
          SelectableText(
            teamSupportEmail,
            style: AppTypography.cardTitle.copyWith(color: AppColors.primary),
          ),
        ],
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.copy_outlined, size: 18),
          label: const Text('Sao chép email'),
          onPressed: () async {
            await Clipboard.setData(const ClipboardData(text: teamSupportEmail));
            if (ctx.mounted) Navigator.pop(ctx);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Đã sao chép $teamSupportEmail'),
                  backgroundColor: AppColors.primary,
                ),
              );
            }
          },
        ),
        ElevatedButton.icon(
          icon: const Icon(Icons.email_outlined, size: 18),
          label: const Text('Gửi email'),
          onPressed: () async {
            final uri = Uri(
              scheme: 'mailto',
              path: teamSupportEmail,
              queryParameters: {
                'subject': '[Cứu trợ lũ lụt] Góp ý / Báo lỗi kỹ thuật',
              },
            );
            var opened = false;
            try {
              opened = await launchUrl(uri);
            } catch (_) {
              opened = false;
            }
            if (!opened) {
              await Clipboard.setData(const ClipboardData(text: teamSupportEmail));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Thiết bị chưa có ứng dụng email. Đã sao chép $teamSupportEmail.'),
                    backgroundColor: AppColors.primary,
                  ),
                );
              }
            }
            if (ctx.mounted) Navigator.pop(ctx);
          },
        ),
      ],
    ),
  );
}

