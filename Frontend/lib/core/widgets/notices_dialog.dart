import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../features/citizen/screens/c08_request_detail_waiting_screen.dart';
import '../../features/dispatch/dispatch_screen.dart';
import '../../features/rescue/screens/r12_assigned_task_detail_screen.dart';
import '../data/push_notification_service.dart';
import '../data/relief_repository.dart';
import '../data/request_presentation.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'auth_guard.dart';
import 'pagination_bar.dart';
import 'permission_helper.dart';
import 'sync_status.dart';

bool _isFlutterTestEnv() {
  if (kIsWeb) return false;
  try {
    return Platform.environment.containsKey('FLUTTER_TEST');
  } catch (_) {
    return false;
  }
}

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
  final rootNavigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.canvas,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _NoticesSheet(
      rootNavigator: rootNavigator,
      messenger: messenger,
    ),
  );
}

class _NoticesSheet extends StatefulWidget {
  final NavigatorState rootNavigator;
  final ScaffoldMessengerState messenger;

  const _NoticesSheet({
    required this.rootNavigator,
    required this.messenger,
  });

  @override
  State<_NoticesSheet> createState() => _NoticesSheetState();
}

class _NoticesSheetState extends State<_NoticesSheet> {
  final _scrollCtrl = ScrollController();
  bool _markingAll = false;
  bool _onlyUnread = false;
  bool _notificationGranted = false;
  int _currentPage = 1;
  bool _loadingMore = false;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  @override
  void initState() {
    super.initState();
    _checkNotificationPermission();
  }

  Future<void> _checkNotificationPermission() async {
    if (kIsWeb || _isFlutterTestEnv()) return;
    try {
      final granted = await Permission.notification.isGranted;
      if (mounted && granted) {
        setState(() => _notificationGranted = true);
      }
    } catch (_) {}
  }

  Future<void> _markAllRead() async {
    if (_markingAll) return;
    setState(() => _markingAll = true);
    try {
      await reliefRepository.markAllNoticesRead();
      if (mounted) {
        widget.messenger.showSnackBar(
          const SnackBar(
            content: Text('Đã đánh dấu tất cả thông báo là đã đọc.'),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    } catch (error) {
      if (mounted) showFailure(context, error);
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _openNotice(Map<String, dynamic> notice) async {
    final noticeId = notice['id']?.toString();
    final isUnread = notice['read'] != true;
    if (isUnread && noticeId != null && noticeId.isNotEmpty) {
      try {
        await reliefRepository.markNoticeRead(noticeId);
      } catch (_) {}
    }

    final requestId = notice['requestId']?.toString().trim() ?? '';
    if (requestId.isEmpty) return;

    if (mounted) Navigator.of(context).pop();

    final role = (reliefRepository.account?['role'] ?? 'citizen').toString();
    final Widget destination = switch (role) {
      'rescue' => R12AssignedTaskDetailScreen(taskId: requestId),
      'admin' => DispatchDetail(
          item: {
            'id': requestId,
            'revision': 1,
            'status': 'waiting',
            'urgency': 'Khẩn cấp',
            'people': 1,
            'types': const <String>[],
          },
          mode: 'admin',
        ),
      _ => C08RequestDetailWaitingScreen(requestId: requestId),
    };
    await widget.rootNavigator.push(
      MaterialPageRoute(builder: (_) => destination),
    );
  }

  Future<void> _requestNotificationPermission() async {
    final outcome = await PermissionHelper.ensureNotificationPermission(
      context,
    );
    if (!mounted) return;
    if (outcome == PermissionOutcome.granted) {
      setState(() => _notificationGranted = true);
      unawaited(pushNotificationService.syncToken());
      widget.messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Đã bật thông báo đẩy trên thiết bị.',
          ),
          backgroundColor: AppColors.primary,
        ),
      );
    } else if (outcome == PermissionOutcome.denied) {
      widget.messenger.showSnackBar(
        const SnackBar(
          content: Text('Bạn vẫn có thể xem thông báo trực tiếp trong ứng dụng.'),
        ),
      );
    }
  }

  String _relativeTime(String? raw) {
    final dt = DateTime.tryParse(raw ?? '')?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'Vừa xong';
    if (diff.inMinutes < 60) return '${diff.inMinutes} phút trước';
    if (diff.inHours < 24 && dt.day == DateTime.now().day) {
      return '${diff.inHours} giờ trước';
    }
    return formatTimestamp(raw);
  }

  bool _isToday(String? raw) {
    final dt = DateTime.tryParse(raw ?? '')?.toLocal();
    if (dt == null) return false;
    final now = DateTime.now();
    return dt.year == now.year && dt.month == now.month && dt.day == now.day;
  }

  ({IconData icon, Color color, String badge}) _metaFor(
    Map<String, dynamic> notice,
  ) {
    final category = (notice['category'] ?? '').toString();
    final kind = (notice['kind'] ?? '').toString();
    if (kind == 'flood_alert' || category == 'floodAlerts') {
      return (
        icon: Icons.water_drop_rounded,
        color: AppColors.danger,
        badge: 'Cảnh báo lũ',
      );
    }
    if (category == 'needsInfoAlerts' ||
        kind == 'needs_info' ||
        kind == 'verification_needed') {
      return (
        icon: Icons.warning_amber_rounded,
        color: const Color(0xFFD97706),
        badge: 'Cần bổ sung',
      );
    }
    if (category == 'taskChanges' ||
        kind.startsWith('task.') ||
        kind.startsWith('dispatch.')) {
      return (
        icon: Icons.local_shipping_outlined,
        color: AppColors.primary,
        badge: 'Tiến độ cứu hộ',
      );
    }
    return (
      icon: Icons.notifications_active_outlined,
      color: AppColors.primary,
      badge: 'Thông báo',
    );
  }

  Widget _buildNoticeCard(Map<String, dynamic> notice) {
    final isRead = notice['read'] == true;
    final hasRequest =
        (notice['requestId']?.toString().trim() ?? '').isNotEmpty;
    final meta = _metaFor(notice);

    return Material(
      color: isRead
          ? AppColors.surface
          : const Color(0xFFF0F9F8),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openNotice(notice),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isRead
                  ? AppColors.borderSubtle
                  : AppColors.primary.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: meta.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(meta.icon, color: meta.color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: meta.color.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            meta.badge,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: meta.color,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _relativeTime(notice['createdAt']?.toString()),
                          style: AppTypography.secondary.copyWith(fontSize: 12),
                        ),
                        if (!isRead) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: AppColors.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      notice['message']?.toString() ?? '',
                      style: (isRead ? AppTypography.body : AppTypography.bodyMedium)
                          .copyWith(fontSize: 15, height: 1.4),
                    ),
                    if (hasRequest) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            'Xem chi tiết',
                            style: AppTypography.secondaryMedium.copyWith(
                              fontSize: 13,
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.arrow_forward_ios,
                            size: 11,
                            color: AppColors.primary,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _goNextPage(int safePage, int visibleCount) async {
    if (safePage * kAppPageSize < visibleCount) {
      setState(() => _currentPage = safePage + 1);
      _scrollToTop();
      return;
    }
    if (_loadingMore || reliefRepository.noticesNextCursor == null) return;
    setState(() => _loadingMore = true);
    try {
      await reliefRepository.loadMoreNotices();
      if (mounted) {
        setState(() => _currentPage = safePage + 1);
        _scrollToTop();
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.88;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ListenableBuilder(
        listenable: reliefRepository,
        builder: (context, _) {
          final allNotices = reliefRepository.notices;
          final unreadCount = allNotices.where((n) => n['read'] != true).length;
          final visibleNotices = _onlyUnread
              ? allNotices.where((n) => n['read'] != true).toList()
              : allNotices;
          final safePage = clampPage(_currentPage, visibleNotices.length);
          final pageNotices = paginateSlice(visibleNotices, safePage);
          final hasNext = hasNextPagedItem(
            safePage,
            visibleNotices.length,
            hasRemoteMore: reliefRepository.noticesNextCursor != null,
          );
          final todayNotices = pageNotices
              .where((n) => _isToday(n['createdAt']?.toString()))
              .toList();
          final earlierNotices = pageNotices
              .where((n) => !_isToday(n['createdAt']?.toString()))
              .toList();

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag handle
              Container(
                color: AppColors.surface,
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  children: [
                    Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    'Thông báo',
                                    style: AppTypography.sectionTitle,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (unreadCount > 0) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.danger,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      '$unreadCount',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (unreadCount > 0)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _markingAll ? null : _markAllRead,
                              icon: _markingAll
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.done_all, size: 18),
                              label: const Text('Đọc tất cả'),
                            ),
                          IconButton(
                            tooltip: 'Đóng',
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                    // Filter chips (Tất cả / Chưa đọc)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: Text('Tất cả (${allNotices.length})'),
                            selected: !_onlyUnread,
                            onSelected: (_) => setState(() {
                              _onlyUnread = false;
                              _currentPage = 1;
                            }),
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: Text('Chưa đọc ($unreadCount)'),
                            selected: _onlyUnread,
                            onSelected: (_) => setState(() {
                              _onlyUnread = true;
                              _currentPage = 1;
                            }),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.borderSubtle),

              // Banner xin quyền thông báo — chỉ hiện khi CHƯA cấp quyền
              if (!_notificationGranted && !kIsWeb)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.notifications_active_outlined,
                            size: 18,
                            color: AppColors.primaryDark,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Bật thông báo đẩy khi tắt app',
                            style: AppTypography.secondaryMedium.copyWith(
                              fontSize: 13,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                      ),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: _requestNotificationPermission,
                        child: const Text('Cho phép thông báo'),
                      ),
                    ],
                  ),
                ),

              Flexible(
                child: visibleNotices.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 56),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.notifications_off_outlined,
                              size: 44,
                              color: AppColors.textMuted,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              _onlyUnread
                                  ? 'Không có thông báo chưa đọc.'
                                  : 'Chưa có thông báo.',
                              style: AppTypography.secondary,
                            ),
                          ],
                        ),
                      )
                    : ListView(
                        controller: _scrollCtrl,
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        children: [
                          if (todayNotices.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8, left: 2),
                              child: Text(
                                'Hôm nay',
                                style: AppTypography.secondaryMedium.copyWith(
                                  fontSize: 13,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                            for (final n in todayNotices) ...[
                              _buildNoticeCard(n),
                              const SizedBox(height: 10),
                            ],
                          ],
                          if (earlierNotices.isNotEmpty) ...[
                            Padding(
                              padding: EdgeInsets.only(
                                top: todayNotices.isNotEmpty ? 6 : 0,
                                bottom: 8,
                                left: 2,
                              ),
                              child: Text(
                                'Trước đó',
                                style: AppTypography.secondaryMedium.copyWith(
                                  fontSize: 13,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                            for (final n in earlierNotices) ...[
                              _buildNoticeCard(n),
                              const SizedBox(height: 10),
                            ],
                          ],
                          PaginationBar(
                            currentPage: safePage,
                            currentCount: pageNotices.length,
                            hasPrevious: safePage > 1,
                            hasNext: hasNext,
                            loading: _loadingMore,
                            onPrevious: () {
                              setState(() => _currentPage = safePage - 1);
                              _scrollToTop();
                            },
                            onNext: () =>
                                _goNextPage(safePage, visibleNotices.length),
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
