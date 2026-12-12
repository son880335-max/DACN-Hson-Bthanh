import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../features/citizen/screens/citizen_shell_screen.dart';
import '../data/api_client.dart';
import '../data/relief_repository.dart';
import '../data/request_presentation.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'auth_guard.dart';
import 'sync_status.dart';

Future<void> showDeleteAccountFlow(BuildContext context) async {
  final deleted = await showDialog<bool>(
    context: context,
    builder: (_) => const _DeleteAccountDialog(),
  );
  if (deleted == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Đã xóa tài khoản.'),
        backgroundColor: AppColors.primary,
      ),
    );
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const CitizenShellScreen()),
      (_) => false,
    );
  }
}

class PersonalDataRightsSection extends StatefulWidget {
  const PersonalDataRightsSection({super.key});

  @override
  State<PersonalDataRightsSection> createState() =>
      _PersonalDataRightsSectionState();
}

class _PersonalDataRightsSectionState extends State<PersonalDataRightsSection> {
  bool _busy = false;

  Future<bool> _ensureAuthenticated(String reason) async {
    if (reliefRepository.signedIn) return true;
    return ensureCitizenSignedIn(context, reason: reason);
  }

  Future<void> _handleExportMyData() async {
    if (_busy) return;
    final ok = await _ensureAuthenticated(
      'Đăng nhập để xem và tải toàn bộ dữ liệu cá nhân của bạn.',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final data = await reliefRepository.exportMyPersonalData();
      if (!mounted) return;
      setState(() => _busy = false);
      final prettyJson = const JsonEncoder.withIndent('  ').convert(data);
      final reqCount = (data['requests'] as List? ?? const []).length;
      final auditCount =
          (data['recentAccessAudits'] as List? ?? const []).length;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Dữ liệu cá nhân của tôi'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Trích xuất lúc: ${formatTimestamp(data['exportedAt']?.toString(), seconds: true)}\n'
                    'Số yêu cầu cứu trợ: $reqCount • Nhật ký truy cập PII: $auditCount',
                    style: AppTypography.secondaryMedium,
                  ),
                  const Divider(height: 16),
                  SelectableText(
                    prettyJson.length > 6000
                        ? '${prettyJson.substring(0, 6000)}\n... (sao chép để lấy toàn bộ JSON)'
                        : prettyJson,
                    style: const TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Đóng'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: prettyJson));
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Đã sao chép toàn bộ dữ liệu cá nhân (JSON) vào khay nhớ tạm.',
                      ),
                      backgroundColor: AppColors.primary,
                    ),
                  );
                }
              },
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Sao chép JSON'),
            ),
          ],
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleWithdrawConsent() async {
    if (_busy) return;
    final ok = await _ensureAuthenticated(
      'Đăng nhập để quản lý sự đồng ý xử lý dữ liệu cá nhân.',
    );
    if (!ok || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rút lại sự đồng ý xử lý dữ liệu'),
        content: const Text(
          'Theo Luật Bảo vệ dữ liệu cá nhân 2025 (Luật 91/2025/QH15):\n\n'
          '• Khi rút lại sự đồng ý, hệ thống sẽ ngừng tiếp nhận các yêu cầu hỗ trợ thông thường mới cho đến khi bạn xác nhận đồng ý trở lại.\n'
          '• Trong tình huống nguy hiểm trực tiếp đến tính mạng, bạn vẫn có thể gửi Báo cáo khẩn cấp (SOS) theo căn cứ bảo vệ tính mạng (Điều 17 NĐ 13/2023/NĐ-CP).\n'
          '• Việc rút lại sự đồng ý không làm ảnh hưởng đến tính hợp pháp của việc xử lý dữ liệu đã thực hiện trước đó.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận rút đồng ý'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await reliefRepository.withdrawConsent();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã rút lại sự đồng ý xử lý dữ liệu cá nhân.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleDeleteAccount() async {
    if (_busy) return;
    final ok = await _ensureAuthenticated(
      'Đăng nhập để thực hiện yêu cầu xóa tài khoản và ẩn danh dữ liệu.',
    );
    if (!ok || !mounted) return;

    final deleted = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteAccountDialog(),
    );
    if (deleted == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã xóa tài khoản và ẩn danh dữ liệu cá nhân.'),
          backgroundColor: AppColors.primary,
        ),
      );
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const CitizenShellScreen()),
        (_) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: reliefRepository,
      builder: (context, _) {
        final signedIn = reliefRepository.signedIn;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Quyền dữ liệu cá nhân (Luật BVDLCN 2025)',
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
                  if (_busy) const LinearProgressIndicator(),
                  ListTile(
                    leading: const Icon(
                      Icons.download_for_offline_outlined,
                      color: AppColors.primary,
                    ),
                    title: Text(
                      'Xem / Tải dữ liệu cá nhân của tôi',
                      style: AppTypography.bodyMedium,
                    ),
                    subtitle: Text(
                      signedIn
                          ? 'Trích xuất hồ sơ tài khoản, yêu cầu và nhật ký truy cập PII (JSON)'
                          : 'Đăng nhập để trích xuất dữ liệu cá nhân của bạn',
                      style: AppTypography.secondary,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : _handleExportMyData,
                  ),
                  const Divider(height: 1, color: AppColors.borderSubtle),
                  ListTile(
                    leading: const Icon(
                      Icons.remove_moderator_outlined,
                      color: AppColors.warning,
                    ),
                    title: Text(
                      'Rút lại sự đồng ý xử lý dữ liệu',
                      style: AppTypography.bodyMedium,
                    ),
                    subtitle: Text(
                      'Dừng xử lý theo sự đồng ý cho các yêu cầu hỗ trợ thường mới',
                      style: AppTypography.secondary,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : _handleWithdrawConsent,
                  ),
                  const Divider(height: 1, color: AppColors.borderSubtle),
                  ListTile(
                    leading: const Icon(
                      Icons.person_remove_outlined,
                      color: AppColors.danger,
                    ),
                    title: Text(
                      'Xóa tài khoản & ẩn danh dữ liệu',
                      style: AppTypography.bodyMedium.copyWith(
                        color: AppColors.danger,
                      ),
                    ),
                    subtitle: Text(
                      'Đóng tài khoản vĩnh viễn và ẩn danh PII khi không còn đơn mở',
                      style: AppTypography.secondary,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : _handleDeleteAccount,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _passwordCtrl = TextEditingController();
  bool _confirmed = false;
  bool _submitting = false;
  String? _errorText;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _passwordCtrl.text;
    if (password.isEmpty) {
      setState(() => _errorText = 'Vui lòng nhập mật khẩu hiện tại để xác nhận.');
      return;
    }
    if (!_confirmed) {
      setState(() => _errorText = 'Vui lòng đánh dấu ô xác nhận xóa tài khoản.');
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      await reliefRepository.deleteMyAccount(password);
      if (mounted) Navigator.pop(context, true);
    } on ApiFailure catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Xóa tài khoản'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Tài khoản sẽ bị đóng vĩnh viễn và thông tin cá nhân trên các yêu cầu cũ sẽ được ẩn đi. Không thể xóa nếu bạn vẫn còn yêu cầu cứu trợ đang mở.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Mật khẩu hiện tại',
              prefixIcon: Icon(Icons.lock_outline),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: _confirmed,
                activeColor: AppColors.danger,
                onChanged: _submitting
                    ? null
                    : (v) => setState(() => _confirmed = v ?? false),
              ),
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Tôi hiểu rõ hệ quả và xác nhận xóa tài khoản này.',
                  ),
                ),
              ),
            ],
          ),
          if (_errorText != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorText!,
              style: const TextStyle(color: AppColors.danger, fontSize: 13),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context, false),
          child: const Text('Hủy'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Đang xóa...' : 'Xóa tài khoản'),
        ),
      ],
    );
  }
}

