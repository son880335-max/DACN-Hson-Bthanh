import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/pagination_bar.dart';
import '../../../core/widgets/sync_status.dart';

class M20AdminSettingsScreen extends StatefulWidget {
  const M20AdminSettingsScreen({super.key});

  @override
  State<M20AdminSettingsScreen> createState() => _M20AdminSettingsScreenState();
}

class _M20AdminSettingsScreenState extends State<M20AdminSettingsScreen> {
  final _hourCtrl = TextEditingController();
  final _dayCtrl = TextEditingController();
  final _cooldownCtrl = TextEditingController();
  final _ttlCtrl = TextEditingController();
  final _attemptsCtrl = TextEditingController();
  final _smsHourCtrl = TextEditingController(text: '3');
  final _smsDayCtrl = TextEditingController(text: '10');
  final _smsGatewayCtrl = TextEditingController();
  final _accountSearchCtrl = TextEditingController();
  final _newTypeCtrl = TextEditingController();
  final _newUrgencyCtrl = TextEditingController();

  static const Map<String, String> _permissionLabels = {
    'requests:read': 'Xem yêu cầu & thống kê',
    'requests:review': 'Xác minh & điều phối yêu cầu',
    'teams:manage': 'Duyệt / đình chỉ đội cứu hộ',
    'accounts:manage': 'Khóa tài khoản & phân quyền',
    'settings:manage': 'Cấu hình hệ thống & danh mục',
    'audit:read': 'Xem nhật ký thao tác',
    'reports:export': 'Xuất báo cáo',
  };

  List<Map<String, dynamic>> _accounts = [];
  List<Map<String, dynamic>> _audit = [];
  List<Map<String, dynamic>> _smsQueue = [];
  List<Map<String, dynamic>> _offlineConflicts = [];
  String? _accountsCursor, _auditCursor, _smsCursor, _conflictsCursor;
  int? _accountsTotal, _smsTotal, _conflictsTotal;
  int _accountsPage = 1, _auditPage = 1, _smsPage = 1, _conflictsPage = 1;
  bool _accountsMoreLoading = false,
      _auditMoreLoading = false,
      _smsMoreLoading = false,
      _conflictsMoreLoading = false;
  List<String> _catalogTypes = [];
  List<String> _catalogUrgencies = [];
  String? _auditFilter;
  bool _smsRequirePin = true;
  bool _smsWebhookEnabled = true;
  bool _loading = true;
  bool _saving = false;
  bool _savingSms = false;
  bool _savingCatalogs = false;
  bool _accountsLoading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _dayCtrl.dispose();
    _cooldownCtrl.dispose();
    _ttlCtrl.dispose();
    _attemptsCtrl.dispose();
    _smsHourCtrl.dispose();
    _smsDayCtrl.dispose();
    _smsGatewayCtrl.dispose();
    _accountSearchCtrl.dispose();
    _newTypeCtrl.dispose();
    _newUrgencyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await reliefRepository.getOtpLimits();
      if (!mounted) return;
      _hourCtrl.text = '${data['maxSendsPerHour'] ?? 5}';
      _dayCtrl.text = '${data['maxSendsPerDay'] ?? 15}';
      _cooldownCtrl.text = '${data['resendCooldownSeconds'] ?? 60}';
      _ttlCtrl.text = '${data['ttlMinutes'] ?? 5}';
      _attemptsCtrl.text = '${data['maxVerifyAttempts'] ?? 5}';
      await reliefRepository.loadCatalogs();
      _catalogTypes = List<String>.from(reliefRepository.reliefTypes);
      _catalogUrgencies = List<String>.from(reliefRepository.urgencyLevels);
      await _loadAccounts();
      await _loadSmsData();
      await _loadOfflineConflicts();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadSmsData() async {
    try {
      final sms = await reliefRepository.adminGetSmsSettings();
      final queuePage = await reliefRepository.adminListSmsQueuePage();
      if (!mounted) return;
      setState(() {
        _smsHourCtrl.text = '${sms['maxPerHour'] ?? 3}';
        _smsDayCtrl.text = '${sms['maxPerDay'] ?? 10}';
        _smsGatewayCtrl.text = '${sms['gatewayPhone'] ?? ''}';
        _smsRequirePin = sms['requirePin'] != false;
        _smsWebhookEnabled = sms['webhookEnabled'] != false;
        _smsQueue = List<Map<String, dynamic>>.from(queuePage['items'] as List);
        _smsCursor = queuePage['nextCursor']?.toString();
        _smsTotal = queuePage['total'] as int?;
        _smsPage = 1;
      });
    } catch (_) {
      // Optional in standalone OTP limit widget tests.
    }
  }

  Future<void> _nextSmsPage(int safePage) async {
    if (safePage * kAppPageSize < _smsQueue.length) {
      setState(() => _smsPage = safePage + 1);
      return;
    }
    if (_smsMoreLoading || _smsCursor == null) return;
    setState(() => _smsMoreLoading = true);
    try {
      final page = await reliefRepository.adminListSmsQueuePage(
        before: _smsCursor,
      );
      if (!mounted) return;
      final fetched = List<Map<String, dynamic>>.from(page['items'] as List);
      setState(() {
        _smsQueue = [
          ..._smsQueue,
          ...fetched.where((e) => !_smsQueue.any((x) => x['id'] == e['id'])),
        ];
        _smsCursor = page['nextCursor']?.toString();
        _smsTotal = (page['total'] as int?) ?? _smsTotal;
        _smsPage = safePage + 1;
      });
    } finally {
      if (mounted) setState(() => _smsMoreLoading = false);
    }
  }

  Future<void> _saveSmsSettings() async {
    final maxH = int.tryParse(_smsHourCtrl.text.trim());
    final maxD = int.tryParse(_smsDayCtrl.text.trim());
    if (maxH == null || maxD == null || maxD < maxH) {
      showFailure(context, 'Giới hạn SMS không hợp lệ (ngày phải >= giờ).');
      return;
    }
    setState(() => _savingSms = true);
    try {
      await reliefRepository.adminUpdateSmsSettings({
        'maxPerHour': maxH,
        'maxPerDay': maxD,
        'requirePin': _smsRequirePin,
        'gatewayPhone': _smsGatewayCtrl.text.trim(),
        'webhookEnabled': _smsWebhookEnabled,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã lưu cấu hình SMS cứu trợ.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } finally {
      if (mounted) setState(() => _savingSms = false);
    }
  }

  Future<void> _resolveSms(Map<String, dynamic> item, String decision) async {
    final body = <String, dynamic>{'decision': decision};
    if (decision == 'create_request') {
      final addrCtrl = TextEditingController(text: item['body']?.toString() ?? '');
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Tạo yêu cầu từ tin nhắn SMS'),
          content: TextField(
            controller: addrCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Địa chỉ chuẩn hóa (ít nhất 5 ký tự)',
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Tạo yêu cầu')),
          ],
        ),
      );
      if (ok != true) return;
      body['address'] = addrCtrl.text.trim();
    }
    try {
      await reliefRepository.adminResolveSmsQueue(item['id'].toString(), body);
      await _loadSmsData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã xử lý tin nhắn SMS trong hàng chờ.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _loadOfflineConflicts() async {
    try {
      final page = await reliefRepository.adminListOfflineConflictsPage();
      if (!mounted) return;
      setState(() {
        _offlineConflicts =
            List<Map<String, dynamic>>.from(page['items'] as List);
        _conflictsCursor = page['nextCursor']?.toString();
        _conflictsTotal = page['total'] as int?;
        _conflictsPage = 1;
      });
    } catch (_) {
      // Optional in standalone widget tests.
    }
  }

  Future<void> _nextConflictsPage(int safePage) async {
    if (safePage * kAppPageSize < _offlineConflicts.length) {
      setState(() => _conflictsPage = safePage + 1);
      return;
    }
    if (_conflictsMoreLoading || _conflictsCursor == null) return;
    setState(() => _conflictsMoreLoading = true);
    try {
      final page = await reliefRepository.adminListOfflineConflictsPage(
        before: _conflictsCursor,
      );
      if (!mounted) return;
      final fetched = List<Map<String, dynamic>>.from(page['items'] as List);
      setState(() {
        _offlineConflicts = [
          ..._offlineConflicts,
          ...fetched.where(
            (e) => !_offlineConflicts.any((x) => x['id'] == e['id']),
          ),
        ];
        _conflictsCursor = page['nextCursor']?.toString();
        _conflictsTotal = (page['total'] as int?) ?? _conflictsTotal;
        _conflictsPage = safePage + 1;
      });
    } finally {
      if (mounted) setState(() => _conflictsMoreLoading = false);
    }
  }

  Future<void> _resolveOfflineConflict(Map<String, dynamic> item) async {
    try {
      await reliefRepository.adminResolveOfflineConflict(
        item['id'].toString(),
        note: 'Quản trị viên đã đối soát xung đột ngoại tuyến',
      );
      await _loadOfflineConflicts();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã đánh dấu đối soát xung đột ngoại tuyến.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _loadAccounts() async {
    setState(() => _accountsLoading = true);
    try {
      final accPage = await reliefRepository.adminListAccountsPage(
        search: _accountSearchCtrl.text,
      );
      List<Map<String, dynamic>> audit = [];
      String? auditCursor;
      try {
        final auditPage = await reliefRepository.adminListAuditPage(
          action: _auditFilter,
        );
        audit = List<Map<String, dynamic>>.from(auditPage['items'] as List);
        auditCursor = auditPage['nextCursor']?.toString();
      } catch (_) {
        // Admin may lack audit:read permission.
      }
      if (!mounted) return;
      setState(() {
        _accounts = List<Map<String, dynamic>>.from(accPage['items'] as List);
        _accountsCursor = accPage['nextCursor']?.toString();
        _accountsTotal = accPage['total'] as int?;
        _accountsPage = 1;
        _audit = audit;
        _auditCursor = auditCursor;
        _auditPage = 1;
      });
    } catch (_) {
      // Optional in standalone OTP limit widget tests.
    } finally {
      if (mounted) setState(() => _accountsLoading = false);
    }
  }

  Future<void> _nextAccountsPage(int safePage) async {
    if (safePage * kAppPageSize < _accounts.length) {
      setState(() => _accountsPage = safePage + 1);
      return;
    }
    if (_accountsMoreLoading || _accountsCursor == null) return;
    setState(() => _accountsMoreLoading = true);
    try {
      final page = await reliefRepository.adminListAccountsPage(
        search: _accountSearchCtrl.text,
        before: _accountsCursor,
      );
      if (!mounted) return;
      final fetched = List<Map<String, dynamic>>.from(page['items'] as List);
      setState(() {
        _accounts = [
          ..._accounts,
          ...fetched.where((e) => !_accounts.any((x) => x['id'] == e['id'])),
        ];
        _accountsCursor = page['nextCursor']?.toString();
        _accountsTotal = (page['total'] as int?) ?? _accountsTotal;
        _accountsPage = safePage + 1;
      });
    } finally {
      if (mounted) setState(() => _accountsMoreLoading = false);
    }
  }

  Future<void> _nextAuditPage(int safePage) async {
    if (safePage * kAppPageSize < _audit.length) {
      setState(() => _auditPage = safePage + 1);
      return;
    }
    if (_auditMoreLoading || _auditCursor == null) return;
    setState(() => _auditMoreLoading = true);
    try {
      final page = await reliefRepository.adminListAuditPage(
        action: _auditFilter,
        before: _auditCursor,
      );
      if (!mounted) return;
      final fetched = List<Map<String, dynamic>>.from(page['items'] as List);
      setState(() {
        _audit = [
          ..._audit,
          ...fetched.where((e) => !_audit.any((x) => x['id'] == e['id'])),
        ];
        _auditCursor = page['nextCursor']?.toString();
        _auditPage = safePage + 1;
      });
    } finally {
      if (mounted) setState(() => _auditMoreLoading = false);
    }
  }

  Future<void> _saveOtpLimits() async {
    final maxHour = int.tryParse(_hourCtrl.text.trim());
    final maxDay = int.tryParse(_dayCtrl.text.trim());
    final cooldown = int.tryParse(_cooldownCtrl.text.trim());
    final ttl = int.tryParse(_ttlCtrl.text.trim());
    final attempts = int.tryParse(_attemptsCtrl.text.trim());
    if (maxHour == null ||
        maxDay == null ||
        cooldown == null ||
        ttl == null ||
        attempts == null) {
      showFailure(context, 'Vui lòng nhập các giá trị số nguyên hợp lệ.');
      return;
    }
    if (maxDay < maxHour) {
      showFailure(
        context,
        'Giới hạn gửi trong ngày phải lớn hơn hoặc bằng giới hạn theo giờ.',
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await reliefRepository.updateOtpLimits({
        'maxSendsPerHour': maxHour,
        'maxSendsPerDay': maxDay,
        'resendCooldownSeconds': cooldown,
        'ttlMinutes': ttl,
        'maxVerifyAttempts': attempts,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã lưu cấu hình giới hạn OTP.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleLock(Map<String, dynamic> acc) async {
    final isLocked = acc['locked'] == true;
    String reason = '';
    if (!isLocked) {
      final entered = await showDialog<String>(
        context: context,
        builder: (_) => _LockReasonDialog(
          title: 'Khóa tài khoản ${acc['displayName']}',
          hintText: 'Nhập lý do khóa tài khoản',
          confirmText: 'Khóa',
        ),
      );
      if (entered == null) return;
      if (entered.length < 3) {
        if (mounted) showFailure(context, 'Vui lòng nhập lý do ít nhất 3 ký tự.');
        return;
      }
      reason = entered;
    }

    try {
      if (isLocked) {
        await reliefRepository.adminUnlockAccount(acc['id']);
      } else {
        await reliefRepository.adminLockAccount(acc['id'], reason);
      }
      await _loadAccounts();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _editPermissions(Map<String, dynamic> acc) async {
    final result = await showDialog<({List<String> permissions, String reason})>(
      context: context,
      builder: (_) => _PermissionEditDialog(
        displayName: (acc['displayName'] ?? '').toString(),
        initialPermissions: List<String>.from(acc['permissions'] as List? ?? []),
        permissionLabels: _permissionLabels,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await reliefRepository.adminUpdatePermissions(
        acc['id'].toString(),
        result.permissions,
        reason: result.reason,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã cập nhật phân quyền tài khoản quản trị.'),
          backgroundColor: AppColors.primary,
        ),
      );
      await _loadAccounts();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _saveCatalogs() async {
    if (_catalogTypes.isEmpty || _catalogUrgencies.isEmpty) {
      showFailure(context, 'Mỗi danh mục cần ít nhất 1 mục đang áp dụng.');
      return;
    }
    setState(() => _savingCatalogs = true);
    try {
      await reliefRepository.adminUpdateCatalogs(
        reliefTypes: _catalogTypes,
        urgencyLevels: _catalogUrgencies,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã lưu và áp dụng danh mục mới toàn ứng dụng.'),
          backgroundColor: AppColors.primary,
        ),
      );
      await _loadAccounts();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } finally {
      if (mounted) setState(() => _savingCatalogs = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Quản trị & Cấu hình hệ thống',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Giới hạn gửi và xác thực OTP',
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Kiểm soát tần suất gửi mã OTP theo từng số điện thoại để hạn chế spam và chi phí tin nhắn.',
                            style: AppTypography.secondary,
                          ),
                          const SizedBox(height: 16),
                          _numberField('Tối đa số lần gửi mỗi giờ (1–50)', _hourCtrl),
                          const SizedBox(height: 12),
                          _numberField('Tối đa số lần gửi mỗi ngày (1–200)', _dayCtrl),
                          const SizedBox(height: 12),
                          _numberField('Thời gian chờ gửi lại (giây, 10–600)', _cooldownCtrl),
                          const SizedBox(height: 12),
                          _numberField('Thời hạn hiệu lực OTP (phút, 1–30)', _ttlCtrl),
                          const SizedBox(height: 12),
                          _numberField('Số lần nhập sai tối đa (3–10)', _attemptsCtrl),
                          const SizedBox(height: 16),
                          AppButton(
                            text: 'Lưu cấu hình OTP',
                            icon: Icons.save_outlined,
                            isLoading: _saving,
                            onPressed: _saveOtpLimits,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Cấu hình SMS cứu trợ dự phòng',
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 6),
                          _numberField('Giới hạn SMS mỗi giờ (1–60)', _smsHourCtrl),
                          const SizedBox(height: 10),
                          _numberField('Giới hạn SMS mỗi ngày (1–500)', _smsDayCtrl),
                          const SizedBox(height: 10),
                          Text('Số tổng đài tiếp nhận SMS', style: AppTypography.secondaryMedium),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _smsGatewayCtrl,
                            decoration: InputDecoration(
                              hintText: 'Ví dụ: 0900xxxxxx',
                              filled: true,
                              fillColor: AppColors.canvas,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Bắt buộc mã PIN trong tin nhắn SMS'),
                            value: _smsRequirePin,
                            onChanged: (v) => setState(() => _smsRequirePin = v),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Cho phép tiếp nhận qua cổng SMS'),
                            value: _smsWebhookEnabled,
                            onChanged: (v) => setState(() => _smsWebhookEnabled = v),
                          ),
                          AppButton(
                            text: 'Lưu cấu hình SMS',
                            icon: Icons.sms_outlined,
                            isLoading: _savingSms,
                            onPressed: _saveSmsSettings,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hàng chờ SMS cần xử lý kỹ thuật (${_smsTotal ?? _smsQueue.length})',
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 8),
                          if (_smsQueue.isEmpty)
                            Text('Chưa có tin nhắn SMS chờ xử lý.', style: AppTypography.secondary),
                          ...() {
                            final safePage = clampPage(_smsPage, _smsQueue.length);
                            final pageSms = paginateSlice(_smsQueue, safePage);
                            return [
                              for (final item in pageSms) ...[
                                Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppColors.canvas,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppColors.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${item['phone']} • ${item['errorCode']}',
                                        style: AppTypography.cardTitle,
                                      ),
                                      Text('${item['errorReason']}', style: AppTypography.secondary),
                                      const SizedBox(height: 4),
                                      Text('Nội dung: ${item['body']}', style: AppTypography.body),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        children: [
                                          TextButton(
                                            onPressed: () => _resolveSms(item, 'create_request'),
                                            child: const Text('Tạo yêu cầu'),
                                          ),
                                          TextButton(
                                            onPressed: () => _resolveSms(item, 'mark_resolved'),
                                            child: const Text('Đánh dấu xong'),
                                          ),
                                          TextButton(
                                            onPressed: () => _resolveSms(item, 'reject'),
                                            child: const Text('Từ chối'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              PaginationBar(
                                currentPage: safePage,
                                currentCount: pageSms.length,
                                totalCount: _smsTotal,
                                hasPrevious: safePage > 1,
                                hasNext: hasNextPagedItem(
                                  safePage,
                                  _smsQueue.length,
                                  hasRemoteMore: _smsCursor != null,
                                ),
                                loading: _smsMoreLoading,
                                onPrevious: () => setState(() => _smsPage = safePage - 1),
                                onNext: () => _nextSmsPage(safePage),
                              ),
                            ];
                          }(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Xung đột đồng bộ ngoại tuyến (${_conflictsTotal ?? _offlineConflicts.length})',
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 8),
                          if (_offlineConflicts.isEmpty)
                            Text(
                              'Không có xung đột đồng bộ ngoại tuyến chờ đối soát.',
                              style: AppTypography.secondary,
                            ),
                          ...() {
                            final safePage = clampPage(_conflictsPage, _offlineConflicts.length);
                            final pageConflicts = paginateSlice(_offlineConflicts, safePage);
                            return [
                              for (final item in pageConflicts)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppColors.canvas,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppColors.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${item['rescuerName'] ?? 'Đội cứu hộ'} • ${item['action']}',
                                        style: AppTypography.cardTitle,
                                      ),
                                      Text(
                                        'Nhiệm vụ: ${item['taskId']} • ${item['conflictReason']}',
                                        style: AppTypography.secondary,
                                      ),
                                      const SizedBox(height: 6),
                                      TextButton(
                                        onPressed: () => _resolveOfflineConflict(item),
                                        child: const Text('Đánh dấu đã đối soát'),
                                      ),
                                    ],
                                  ),
                                ),
                              PaginationBar(
                                currentPage: safePage,
                                currentCount: pageConflicts.length,
                                totalCount: _conflictsTotal,
                                hasPrevious: safePage > 1,
                                hasNext: hasNextPagedItem(
                                  safePage,
                                  _offlineConflicts.length,
                                  hasRemoteMore: _conflictsCursor != null,
                                ),
                                loading: _conflictsMoreLoading,
                                onPrevious: () => setState(() => _conflictsPage = safePage - 1),
                                onNext: () => _nextConflictsPage(safePage),
                              ),
                            ];
                          }(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Khóa / Mở khóa tài khoản', style: AppTypography.cardTitle),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _accountSearchCtrl,
                                  decoration: const InputDecoration(
                                    hintText: 'Tìm SĐT hoặc tên...',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(Icons.search),
                                onPressed: _loadAccounts,
                              ),
                            ],
                          ),
                          if (_accountsLoading) const LinearProgressIndicator(),
                          const SizedBox(height: 8),
                          ...() {
                            final safePage = clampPage(_accountsPage, _accounts.length);
                            final pageAccs = paginateSlice(_accounts, safePage);
                            return [
                              for (final acc in pageAccs)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text('${acc['displayName']} (${acc['role']})'),
                                  subtitle: Text(
                                    '${acc['phone']} • ${acc['locked'] == true ? 'Đang khóa' : 'Hoạt động'}'
                                    '${acc['role'] == 'admin' ? '\nQuyền: ${(acc['permissions'] as List? ?? []).length} mục' : ''}',
                                  ),
                                  trailing: Wrap(
                                    spacing: 4,
                                    children: [
                                      if (acc['role'] == 'admin')
                                        TextButton(
                                          onPressed: () => _editPermissions(acc),
                                          child: const Text('Phân quyền'),
                                        ),
                                      TextButton(
                                        onPressed: () => _toggleLock(acc),
                                        child: Text(acc['locked'] == true ? 'Mở khóa' : 'Khóa'),
                                      ),
                                    ],
                                  ),
                                ),
                              PaginationBar(
                                currentPage: safePage,
                                currentCount: pageAccs.length,
                                totalCount: _accountsTotal,
                                hasPrevious: safePage > 1,
                                hasNext: hasNextPagedItem(
                                  safePage,
                                  _accounts.length,
                                  hasRemoteMore: _accountsCursor != null,
                                ),
                                loading: _accountsMoreLoading,
                                onPrevious: () => setState(() => _accountsPage = safePage - 1),
                                onNext: () => _nextAccountsPage(safePage),
                              ),
                            ];
                          }(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Danh mục loại cứu trợ & mức độ khẩn cấp',
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Thay đổi sẽ được đồng bộ sang màn hình gửi yêu cầu, bản đồ và điều phối.',
                            style: AppTypography.secondary,
                          ),
                          const SizedBox(height: 12),
                          Text('Loại cứu trợ', style: AppTypography.secondaryMedium),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (var i = 0; i < _catalogTypes.length; i++)
                                InputChip(
                                  label: Text(_catalogTypes[i]),
                                  onDeleted: _catalogTypes.length > 1
                                      ? () => setState(() => _catalogTypes.removeAt(i))
                                      : null,
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _newTypeCtrl,
                                  decoration: const InputDecoration(
                                    hintText: 'Thêm loại cứu trợ mới...',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Thêm loại cứu trợ',
                                onPressed: () {
                                  final v = _newTypeCtrl.text.trim();
                                  if (v.length >= 2 && !_catalogTypes.contains(v)) {
                                    setState(() {
                                      _catalogTypes.add(v);
                                      _newTypeCtrl.clear();
                                    });
                                  }
                                },
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text('Mức độ khẩn cấp', style: AppTypography.secondaryMedium),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (var i = 0; i < _catalogUrgencies.length; i++)
                                InputChip(
                                  label: Text(_catalogUrgencies[i]),
                                  onDeleted: _catalogUrgencies.length > 1
                                      ? () => setState(() => _catalogUrgencies.removeAt(i))
                                      : null,
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _newUrgencyCtrl,
                                  decoration: const InputDecoration(
                                    hintText: 'Thêm mức độ khẩn cấp...',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Thêm mức khẩn cấp',
                                onPressed: () {
                                  final v = _newUrgencyCtrl.text.trim();
                                  if (v.length >= 2 && !_catalogUrgencies.contains(v)) {
                                    setState(() {
                                      _catalogUrgencies.add(v);
                                      _newUrgencyCtrl.clear();
                                    });
                                  }
                                },
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          AppButton(
                            text: 'Lưu danh mục',
                            icon: Icons.category_outlined,
                            isLoading: _savingCatalogs,
                            onPressed: _saveCatalogs,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Nhật ký thao tác quan trọng', style: AppTypography.cardTitle),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final entry in <String?, String>{
                                null: 'Tất cả',
                                'dispatch.': 'Điều phối',
                                'account.': 'Tài khoản',
                                'team.': 'Đội cứu hộ',
                              }.entries)
                                ChoiceChip(
                                  label: Text(entry.value),
                                  selected: _auditFilter == entry.key,
                                  onSelected: (_) {
                                    setState(() => _auditFilter = entry.key);
                                    _loadAccounts();
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_audit.isEmpty)
                            Text('Chưa có nhật ký phù hợp.', style: AppTypography.secondary)
                          else
                            ...() {
                              final safePage = clampPage(_auditPage, _audit.length);
                              final pageAudit = paginateSlice(_audit, safePage);
                              return [
                                for (final log in pageAudit)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(
                                      '${log['actorName'] ?? 'Hệ thống'} • ${log['action']} → ${log['targetName']}'
                                      '${(log['reason'] ?? '').toString().isNotEmpty ? ' (${log['reason']})' : ''}',
                                      style: AppTypography.secondary,
                                    ),
                                  ),
                                PaginationBar(
                                  currentPage: safePage,
                                  currentCount: pageAudit.length,
                                  hasPrevious: safePage > 1,
                                  hasNext: hasNextPagedItem(
                                    safePage,
                                    _audit.length,
                                    hasRemoteMore: _auditCursor != null,
                                  ),
                                  loading: _auditMoreLoading,
                                  onPrevious: () =>
                                      setState(() => _auditPage = safePage - 1),
                                  onNext: () => _nextAuditPage(safePage),
                                ),
                              ];
                            }(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _sectionCard({required Widget child}) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    );
  }

  Widget _numberField(String label, TextEditingController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.secondaryMedium),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          style: AppTypography.body,
        ),
      ],
    );
  }
}

class _LockReasonDialog extends StatefulWidget {
  const _LockReasonDialog({
    required this.title,
    required this.hintText,
    required this.confirmText,
  });
  final String title;
  final String hintText;
  final String confirmText;

  @override
  State<_LockReasonDialog> createState() => _LockReasonDialogState();
}

class _LockReasonDialogState extends State<_LockReasonDialog> {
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
        decoration: InputDecoration(hintText: widget.hintText),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}

class _PermissionEditDialog extends StatefulWidget {
  const _PermissionEditDialog({
    required this.displayName,
    required this.initialPermissions,
    required this.permissionLabels,
  });
  final String displayName;
  final List<String> initialPermissions;
  final Map<String, String> permissionLabels;

  @override
  State<_PermissionEditDialog> createState() => _PermissionEditDialogState();
}

class _PermissionEditDialogState extends State<_PermissionEditDialog> {
  late final Set<String> _selected = widget.initialPermissions.toSet();
  final _reasonCtrl = TextEditingController();

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Phân quyền: ${widget.displayName}'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in widget.permissionLabels.entries)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _selected.contains(entry.key),
              title: Text(entry.value),
              subtitle: Text(entry.key),
              onChanged: (v) => setState(() {
                if (v == true) {
                  _selected.add(entry.key);
                } else {
                  _selected.remove(entry.key);
                }
              }),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _reasonCtrl,
            decoration: const InputDecoration(
              labelText: 'Ghi chú thay đổi quyền (tùy chọn)',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            permissions: _selected.toList(),
            reason: _reasonCtrl.text.trim(),
          )),
          child: const Text('Lưu phân quyền'),
        ),
      ],
    );
  }
}
