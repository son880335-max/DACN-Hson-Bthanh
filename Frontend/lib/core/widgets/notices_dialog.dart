import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/relief_repository.dart';
import '../data/request_presentation.dart';
import 'auth_guard.dart';
import 'sync_status.dart';

Future<void> showNotices(BuildContext context) async {
  if (!reliefRepository.signedIn) {
    final signedIn = await ensureCitizenSignedIn(
      context,
      reason: 'Đăng nhập để xem thông báo tiến độ yêu cầu và cảnh báo lũ.',
    );
    if (!signedIn || !context.mounted) return;
  }
  await reliefRepository.refresh();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Thông báo yêu cầu'),
      content: SizedBox(
        width: 400,
        height: 300,
        child: ListenableBuilder(
          listenable: reliefRepository,
          builder: (context, _) => reliefRepository.notices.isEmpty
              ? const Center(child: Text('Chưa có thông báo.'))
              : ListView.builder(
                  itemCount: reliefRepository.notices.length,
                  itemBuilder: (context, index) {
                    final notice = reliefRepository.notices[index];
                    final category = (notice['category'] ?? '').toString();
                    final kind = (notice['kind'] ?? '').toString();
                    final IconData leadingIcon;
                    final Color leadingColor;
                    if (category == 'needsInfoAlerts' ||
                        kind == 'needs_info' ||
                        kind == 'verification_needed') {
                      leadingIcon = Icons.warning_amber_rounded;
                      leadingColor = Colors.orange.shade800;
                    } else if (category == 'taskChanges' ||
                        kind.startsWith('task.')) {
                      leadingIcon = Icons.assignment_late_outlined;
                      leadingColor = Theme.of(context).colorScheme.primary;
                    } else {
                      leadingIcon = Icons.notifications_active_outlined;
                      leadingColor = Theme.of(context).colorScheme.primary;
                    }
                    return ListTile(
                      leading: Icon(leadingIcon, color: leadingColor),
                      title: Text(notice['message']?.toString() ?? ''),
                      subtitle: Text(formatTimestamp(notice['createdAt'])),
                      trailing: notice['read'] == true
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.done),
                              tooltip: 'Đánh dấu đã đọc',
                              onPressed: () async {
                                try {
                                  await reliefRepository.markNoticeRead(
                                    notice['id'],
                                  );
                                } catch (error) {
                                  if (context.mounted) {
                                    showFailure(context, error);
                                  }
                                }
                              },
                            ),
                    );
                  },
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final status = await Permission.notification.request();
            if (ctx.mounted) {
              showFailure(
                ctx,
                status.isGranted
                    ? 'Đã cấp quyền thông báo trên thiết bị. Thông báo yêu cầu hiện được xem trong ứng dụng.'
                    : 'Bạn vẫn có thể xem thông báo trong ứng dụng.',
              );
            }
          },
          child: const Text('Cho phép thông báo'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Đóng'),
        ),
      ],
    ),
  );
}
