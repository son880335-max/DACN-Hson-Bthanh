import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/auth_guard.dart';
import '../../../core/widgets/personal_data_rights_section.dart';
import '../../../core/widgets/sign_out.dart';
import '../../../core/widgets/support_contact.dart';
import '../../auth/screens/a01_role_selection_screen.dart';
import '../../auth/screens/a02_citizen_login_screen.dart';
import '../../auth/screens/a03_citizen_register_screen.dart';
import '../../auth/screens/a06_change_password_screen.dart';
import 'c15_sms_request_screen.dart';
import 'c21_data_privacy_screen.dart';

class C20ProfileScreen extends StatefulWidget {
  const C20ProfileScreen({super.key});

  @override
  State<C20ProfileScreen> createState() => _C20ProfileScreenState();
}

class _C20ProfileScreenState extends State<C20ProfileScreen> {
  bool _requestUpdates = true;
  bool _needsInfoAlerts = true;
  bool _taskChanges = true;
  bool _floodAlertsEnabled = true;
  bool _savingPrefs = false;
  bool _wasSignedIn = false;

  @override
  void initState() {
    super.initState();
    _wasSignedIn = reliefRepository.signedIn;
    reliefRepository.addListener(_onRepoChanged);
    _loadNotificationPrefs();
  }

  Future<void> _loadNotificationPrefs() async {
    if (!reliefRepository.signedIn) return;
    try {
      final prefs = await reliefRepository.getNotificationPreferences();
      if (!mounted) return;
      setState(() {
        _requestUpdates = prefs['requestUpdates'] != false;
        _needsInfoAlerts = prefs['needsInfoAlerts'] != false;
        _taskChanges = prefs['taskChanges'] != false;
        _floodAlertsEnabled = prefs['floodAlerts'] != false;
      });
    } catch (_) {
      // Giữ giá trị mặc định nếu ngoại tuyến.
    }
  }

  Future<void> _updatePref({
    bool? requestUpdates,
    bool? needsInfoAlerts,
    bool? taskChanges,
    bool? floodAlerts,
  }) async {
    if (!reliefRepository.signedIn) {
      final ok = await ensureCitizenSignedIn(
        context,
        reason: 'Đăng nhập để lưu tùy chọn thông báo và cảnh báo lũ.',
      );
      if (!ok || !mounted) return;
    }
    final prev = (
      _requestUpdates,
      _needsInfoAlerts,
      _taskChanges,
      _floodAlertsEnabled,
    );
    setState(() {
      if (requestUpdates != null) _requestUpdates = requestUpdates;
      if (needsInfoAlerts != null) _needsInfoAlerts = needsInfoAlerts;
      if (taskChanges != null) _taskChanges = taskChanges;
      if (floodAlerts != null) _floodAlertsEnabled = floodAlerts;
      _savingPrefs = true;
    });
    try {
      await reliefRepository.updateNotificationPreferences({
        'requestUpdates': _requestUpdates,
        'needsInfoAlerts': _needsInfoAlerts,
        'taskChanges': _taskChanges,
        'floodAlerts': _floodAlertsEnabled,
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _requestUpdates = prev.$1;
        _needsInfoAlerts = prev.$2;
        _taskChanges = prev.$3;
        _floodAlertsEnabled = prev.$4;
      });
      showFailure(context, e);
    } finally {
      if (mounted) setState(() => _savingPrefs = false);
    }
  }

  @override
  void dispose() {
    reliefRepository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() {
    if (!mounted) return;
    final nowSignedIn = reliefRepository.signedIn;
    if (nowSignedIn != _wasSignedIn) {
      _wasSignedIn = nowSignedIn;
      if (nowSignedIn) {
        _loadNotificationPrefs();
      }
    }
    setState(() {});
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'ND';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Future<void> _showEditNameDialog() async {
    if (!await ensureCitizenSignedIn(
      context,
      reason: 'Đăng nhập để cập nhật tên hiển thị tài khoản.',
    )) {
      return;
    }
    if (!mounted) return;
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => _EditNameDialog(
        initialName: reliefRepository.account?['displayName'] ?? '',
      ),
    );
    if (updated == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã cập nhật tên hiển thị thành công.'),
          backgroundColor: AppColors.primary,
        ),
      );
    }
  }

  Future<void> _showSmsPinDialog() async {
    if (!await ensureCitizenSignedIn(
      context,
      reason: 'Đăng nhập để thiết lập mã PIN xác thực SMS cứu trợ.',
    )) {
      return;
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => const _SmsPinDialog(),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã lưu mã PIN SMS cứu trợ.'),
          backgroundColor: AppColors.primary,
        ),
      );
    }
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
              Navigator.of(ctx).pop();
              await signOut(context);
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
              // User / Guest Card
              if (!reliefRepository.signedIn) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.primary),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: const BoxDecoration(
                              color: AppColors.primaryContainer,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.person_outline,
                              color: AppColors.primaryDark,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Chế độ Khách (Người dân)',
                                  style: AppTypography.cardTitle,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Đăng nhập để gửi yêu cầu cứu trợ, theo dõi tiến độ và quản lý dữ liệu cá nhân.',
                                  style: AppTypography.secondary,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      AppButton(
                        text: 'Đăng nhập Người dân',
                        icon: Icons.login,
                        onPressed: () {
                          Navigator.of(context).push<bool>(
                            MaterialPageRoute(
                              builder: (_) => const A02CitizenLoginScreen(
                                returnResultOnSuccess: true,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      AppButton(
                        text: 'Đăng ký tài khoản Người dân',
                        variant: AppButtonVariant.secondary,
                        icon: Icons.person_add_outlined,
                        onPressed: () async {
                          final phone =
                              await Navigator.of(context).push<String>(
                            MaterialPageRoute(
                              builder: (_) => const A03CitizenRegisterScreen(
                                returnResultOnSuccess: true,
                              ),
                            ),
                          );
                          if (phone != null &&
                              phone.isNotEmpty &&
                              context.mounted &&
                              !reliefRepository.signedIn) {
                            await Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                builder: (_) => A02CitizenLoginScreen(
                                  returnResultOnSuccess: true,
                                  initialPhone: phone,
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Dành cho lực lượng cứu hộ & điều phối',
                        style: AppTypography.bodyMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Đội cứu hộ và Quản trị viên bắt buộc đăng nhập bằng tài khoản được duyệt/cấp (không có chế độ khách).',
                        style: AppTypography.secondary.copyWith(fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const A01RoleSelectionScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.directions_boat_outlined),
                        label: const Text('Cổng Đội cứu hộ / Quản trị viên'),
                      ),
                    ],
                  ),
                ),
              ] else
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
                        child: Center(
                          child: Text(
                            _initials(
                              (reliefRepository.account?['displayName'] ?? '')
                                  .toString(),
                            ),
                            style: const TextStyle(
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
                                        'Người dân',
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
                        'Cập nhật trạng thái yêu cầu',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Khi có đội tiếp nhận, đang di chuyển, đến nơi hoặc hoàn thành',
                        style: AppTypography.secondary,
                      ),
                      value: _requestUpdates,
                      activeThumbColor: AppColors.primary,
                      onChanged: _savingPrefs
                          ? null
                          : (val) => _updatePref(requestUpdates: val),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    SwitchListTile(
                      title: Text(
                        'Cảnh báo cần bổ sung thông tin',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Thông báo ngay khi quản trị viên cần thêm thông tin xác minh',
                        style: AppTypography.secondary,
                      ),
                      value: _needsInfoAlerts,
                      activeThumbColor: AppColors.primary,
                      onChanged: _savingPrefs
                          ? null
                          : (val) => _updatePref(needsInfoAlerts: val),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    SwitchListTile(
                      title: Text(
                        'Thay đổi quan trọng về nhiệm vụ',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Thông báo khi nhiệm vụ được điều phối hoặc chuyển đội',
                        style: AppTypography.secondary,
                      ),
                      value: _taskChanges,
                      activeThumbColor: AppColors.primary,
                      onChanged: _savingPrefs
                          ? null
                          : (val) => _updatePref(taskChanges: val),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    SwitchListTile(
                      title: Text(
                        'Nhận cảnh báo ngập lụt',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Thông báo khi có cảnh báo mực nước hoặc điểm ngập mới',
                        style: AppTypography.secondary,
                      ),
                      value: _floodAlertsEnabled,
                      activeThumbColor: AppColors.primary,
                      onChanged: _savingPrefs
                          ? null
                          : (val) => _updatePref(floodAlerts: val),
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    ListTile(
                      leading: const Icon(
                        Icons.sms_outlined,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        'Gửi yêu cầu cứu trợ qua SMS',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Soạn tin nhắn theo cú pháp chuẩn khi mất Internet',
                        style: AppTypography.secondary,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const C15SmsRequestScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    ListTile(
                      leading: const Icon(
                        Icons.pin_outlined,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        'Thiết lập mã PIN SMS cứu trợ',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        'Dùng xác thực khi gửi yêu cầu qua SMS không có mạng',
                        style: AppTypography.secondary,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _showSmsPinDialog,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Quyền chủ thể dữ liệu theo Luật BVDLCN 2025
              const PersonalDataRightsSection(),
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
                        showDialog<void>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Kỹ năng an toàn mùa lũ'),
                            content: const Text(
                              '1. Ngắt cầu dao điện và khóa van gas khi nước bắt đầu tràn vào nhà.\n'
                              '2. Chuẩn bị nước sạch, thực phẩm khô, đèn pin, thuốc cơ bản và giấy tờ bọc kín.\n'
                              '3. Di chuyển sớm lên vị trí cao hơn, không lội qua vùng nước chảy xiết.\n'
                              '4. Khẩn cấp gọi 112 (cứu nạn) hoặc 114 (cứu hộ) và gửi yêu cầu qua app/SMS.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: const Text('Đã hiểu'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, color: AppColors.borderSubtle),
                    ListTile(
                      leading: const Icon(
                        Icons.email_outlined,
                        color: AppColors.primary,
                      ),
                      title: Text(
                        'Liên hệ góp ý / Báo lỗi kỹ thuật',
                        style: AppTypography.bodyMedium,
                      ),
                      subtitle: Text(
                        teamSupportEmail,
                        style: AppTypography.secondary,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => showSupportEmailDialog(context),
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
                      onTap: () async {
                        if (!await ensureCitizenSignedIn(
                          context,
                          reason: 'Đăng nhập để đổi mật khẩu tài khoản.',
                        )) {
                          return;
                        }
                        if (!context.mounted) return;
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const A06ChangePasswordScreen(),
                          ),
                        );
                      },
                    ),
                    if (reliefRepository.signedIn) ...[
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

class _EditNameDialog extends StatefulWidget {
  const _EditNameDialog({required this.initialName});
  final String initialName;

  @override
  State<_EditNameDialog> createState() => _EditNameDialogState();
}

class _EditNameDialogState extends State<_EditNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Đổi tên hiển thị', style: AppTypography.cardTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'Nhập tên hiển thị mới (2-80 ký tự)',
          labelText: 'Họ và tên',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Hủy',
            style: AppTypography.button.copyWith(color: AppColors.textSecondary),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.onPrimary,
          ),
          onPressed: () async {
            final newName = _controller.text.trim();
            if (newName.length < 2 || newName.length > 80) {
              showFailure(context, 'Tên hiển thị phải từ 2 đến 80 ký tự.');
              return;
            }
            try {
              await reliefRepository.updateProfile(newName);
              if (context.mounted) Navigator.of(context).pop(true);
            } on ApiFailure catch (e) {
              if (context.mounted) showFailure(context, e.message);
            } catch (_) {
              if (context.mounted) {
                showFailure(context, 'Cập nhật tên không thành công.');
              }
            }
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}

class _SmsPinDialog extends StatefulWidget {
  const _SmsPinDialog();

  @override
  State<_SmsPinDialog> createState() => _SmsPinDialogState();
}

class _SmsPinDialogState extends State<_SmsPinDialog> {
  final _pinCtrl = TextEditingController();

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Thiết lập mã PIN SMS', style: AppTypography.cardTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mã PIN gồm 4–6 chữ số để xác thực khi bạn gửi tin nhắn SMS cứu trợ lúc mất Internet.',
            style: AppTypography.secondary,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pinCtrl,
            keyboardType: TextInputType.number,
            maxLength: 6,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Mã PIN mới (4–6 số)',
              counterText: '',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          onPressed: () async {
            final pin = _pinCtrl.text.trim();
            if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
              showFailure(context, 'Mã PIN phải gồm 4 đến 6 chữ số.');
              return;
            }
            try {
              await reliefRepository.setSmsPin(pin);
              if (context.mounted) Navigator.pop(context, true);
            } on ApiFailure catch (e) {
              if (context.mounted) showFailure(context, e.message);
            }
          },
          child: const Text('Lưu mã PIN'),
        ),
      ],
    );
  }
}
