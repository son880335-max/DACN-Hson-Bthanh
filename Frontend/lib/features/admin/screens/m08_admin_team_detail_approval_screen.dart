import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';

class M08AdminTeamDetailApprovalScreen extends StatefulWidget {
  final String teamId;

  const M08AdminTeamDetailApprovalScreen({super.key, required this.teamId});

  @override
  State<M08AdminTeamDetailApprovalScreen> createState() =>
      _M08AdminTeamDetailApprovalScreenState();
}

class _M08AdminTeamDetailApprovalScreenState
    extends State<M08AdminTeamDetailApprovalScreen> {
  Map<String, dynamic>? _team;
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final detail = await reliefRepository.adminGetTeam(widget.teamId);
      if (!mounted) return;
      setState(() => _team = detail);
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _review(String decision, {bool requireReason = false}) async {
    String reason = '';
    if (requireReason) {
      final entered = await showDialog<String>(
        context: context,
        builder: (_) => _TeamReviewReasonDialog(
          title: decision == 'rejected'
              ? 'Từ chối hồ sơ đội'
              : 'Tạm đình chỉ đội cứu hộ',
        ),
      );
      if (entered == null) return;
      if (entered.length < 3) {
        if (mounted) {
          showFailure(context, 'Vui lòng nhập lý do tối thiểu 3 ký tự.');
        }
        return;
      }
      reason = entered;
    }

    setState(() => _submitting = true);
    try {
      await reliefRepository.adminReviewTeam(widget.teamId, decision, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            decision == 'approved'
                ? 'Đã phê duyệt đội cứu hộ.'
                : decision == 'rejected'
                ? 'Đã từ chối hồ sơ đội.'
                : 'Đã tạm đình chỉ đội cứu hộ.',
          ),
          backgroundColor: AppColors.primary,
        ),
      );
      Navigator.of(context).pop(true);
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _previewDoc(Map<String, dynamic> doc) async {
    if (doc['mimeType'] == 'application/pdf') {
      showFailure(
        context,
        'Tệp PDF "${doc['originalName']}" (${((doc['byteLength'] ?? 0) / 1024).ceil()} KB) đã được kiểm tra định dạng hợp lệ.',
      );
      return;
    }
    try {
      final Uint8List bytes = await reliefRepository.downloadTeamDocument(doc['id']);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(doc['title'] ?? '', style: AppTypography.cardTitle),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Đóng'),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) showFailure(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _team;
    final docs = (t?['documents'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final status = (t?['status'] ?? '').toString();

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Chi tiết hồ sơ đội',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : t == null
            ? const Center(child: Text('Không tải được thông tin đội.'))
            : SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t['teamName'] ?? '', style: AppTypography.pageTitle.copyWith(fontSize: 20)),
                          const SizedBox(height: 8),
                          _row('Trạng thái', status),
                          _row('Người phụ trách', '${t['leaderName']}'),
                          if ((t['leaderIdNumber'] ?? '').toString().isNotEmpty)
                            _row('Số CCCD', '${t['leaderIdNumber']}'),
                          _row('Liên hệ', '${t['contactPhone']}'),
                          _row('Tỉnh / Thành', '${t['province']}'),
                          _row('Xã / Phường', (t['communes'] as List? ?? []).join(', ')),
                          _row('Thành viên', '${t['memberCount'] ?? 1} người'),
                          _row('Phương tiện', '${t['vehicles']}'),
                          _row('Vật tư', '${t['supplies']}'),
                          _row('Năng lực', '${t['capabilities']}'),
                          if ((t['reviewReason'] ?? '').toString().isNotEmpty)
                            _row('Lý do trước đó', '${t['reviewReason']}'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tài liệu minh chứng (${docs.length})',
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 8),
                          if (docs.isEmpty)
                            Text('Chưa tải tệp minh chứng nào.', style: AppTypography.secondary),
                          for (final d in docs)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                d['mimeType'] == 'application/pdf'
                                    ? Icons.picture_as_pdf
                                    : Icons.image_outlined,
                                color: AppColors.primary,
                              ),
                              title: Text(d['title'] ?? ''),
                              subtitle: Text(
                                '${d['originalName']} • ${((d['byteLength'] ?? 0) / 1024).ceil()} KB',
                              ),
                              onTap: () => _previewDoc(d),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (status != 'approved')
                      AppButton(
                        text: 'Phê duyệt đội cứu hộ',
                        icon: Icons.check_circle_outline,
                        isLoading: _submitting,
                        onPressed: () => _review('approved'),
                      ),
                    if (status != 'approved') const SizedBox(height: 10),
                    if (status != 'rejected')
                      AppButton(
                        text: 'Từ chối hồ sơ (kèm lý do)',
                        variant: AppButtonVariant.secondary,
                        isLoading: _submitting,
                        onPressed: () => _review('rejected', requireReason: true),
                      ),
                    if (status == 'approved') ...[
                      const SizedBox(height: 10),
                      AppButton(
                        text: 'Tạm đình chỉ đội (kèm lý do)',
                        variant: AppButtonVariant.secondary,
                        isLoading: _submitting,
                        onPressed: () => _review('suspended', requireReason: true),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  Widget _row(String k, String v) {
    if (v.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text('$k: $v', style: AppTypography.body),
    );
  }
}

class _TeamReviewReasonDialog extends StatefulWidget {
  const _TeamReviewReasonDialog({required this.title});
  final String title;

  @override
  State<_TeamReviewReasonDialog> createState() =>
      _TeamReviewReasonDialogState();
}

class _TeamReviewReasonDialogState extends State<_TeamReviewReasonDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        maxLines: 3,
        decoration: const InputDecoration(
          hintText: 'Nhập lý do bắt buộc (tối thiểu 3 ký tự)',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: const Text('Xác nhận'),
        ),
      ],
    );
  }
}
