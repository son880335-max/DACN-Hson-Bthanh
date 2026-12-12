import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/data/vietnam_regions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/permission_helper.dart';
import '../../../core/widgets/sign_out.dart';
import '../../../core/widgets/support_contact.dart';
import '../../../core/widgets/sync_status.dart';
import '../../auth/screens/a06_change_password_screen.dart';

class R06MyTeamScreen extends StatefulWidget {
  const R06MyTeamScreen({super.key});

  @override
  State<R06MyTeamScreen> createState() => _R06MyTeamScreenState();
}

class _R06MyTeamScreenState extends State<R06MyTeamScreen> {
  final _teamNameCtrl = TextEditingController();
  final _leaderNameCtrl = TextEditingController();
  final _leaderIdCtrl = TextEditingController();
  final _contactPhoneCtrl = TextEditingController();
  final _communesCtrl = TextEditingController();
  final _vehiclesCtrl = TextEditingController();
  final _suppliesCtrl = TextEditingController();
  final _capabilitiesCtrl = TextEditingController();

  String _province = vietnamProvinces.first;
  int _memberCount = 1;
  String _status = 'pending';
  String _reviewReason = '';
  List<Map<String, dynamic>> _documents = [];
  bool _loading = true;
  bool _offline = false;
  bool _saving = false;
  bool _uploadingDoc = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _teamNameCtrl.dispose();
    _leaderNameCtrl.dispose();
    _leaderIdCtrl.dispose();
    _contactPhoneCtrl.dispose();
    _communesCtrl.dispose();
    _vehiclesCtrl.dispose();
    _suppliesCtrl.dispose();
    _capabilitiesCtrl.dispose();
    super.dispose();
  }

  void _applyTeamData(Map<String, dynamic> data) {
    if (data['teamName'] == null) return;
    _teamNameCtrl.text = (data['teamName'] ?? '').toString();
    _leaderNameCtrl.text = (data['leaderName'] ?? '').toString();
    _leaderIdCtrl.text = (data['leaderIdNumber'] ?? '').toString();
    _contactPhoneCtrl.text = (data['contactPhone'] ?? '').toString();
    final p = (data['province'] ?? '').toString();
    if (vietnamProvinces.contains(p)) _province = p;
    final comms =
        (data['communes'] as List? ?? []).map((e) => e.toString()).toList();
    _communesCtrl.text = comms.join(', ');
    _memberCount = (data['memberCount'] as num?)?.toInt() ?? 1;
    _vehiclesCtrl.text = (data['vehicles'] ?? '').toString();
    _suppliesCtrl.text = (data['supplies'] ?? '').toString();
    _capabilitiesCtrl.text = (data['capabilities'] ?? '').toString();
    _status = (data['status'] ?? 'pending').toString();
    _reviewReason = (data['reviewReason'] ?? '').toString();
    _documents = (data['documents'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await reliefRepository.getMyTeam();
      if (!mounted) return;
      _offline = false;
      _applyTeamData(data);
    } catch (_) {
      if (!mounted) return;
      final cached = reliefRepository.cachedMyTeam;
      if (cached != null) {
        _offline = true;
        _applyTeamData(cached);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveProfile() async {
    final approved = _status == 'approved';
    final communes = _communesCtrl.text
        .split(RegExp(r'[,;\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (!approved &&
        (_teamNameCtrl.text.trim().length < 2 ||
            _leaderNameCtrl.text.trim().length < 2 ||
            communes.isEmpty)) {
      showFailure(
        context,
        'Vui lòng nhập đầy đủ tên đội, người phụ trách và ít nhất một xã/phường.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final payload = approved
          ? <String, dynamic>{
              'memberCount': _memberCount,
              'vehicles': _vehiclesCtrl.text.trim(),
              'supplies': _suppliesCtrl.text.trim(),
              'capabilities': _capabilitiesCtrl.text.trim(),
            }
          : <String, dynamic>{
              'teamName': _teamNameCtrl.text.trim(),
              'leaderName': _leaderNameCtrl.text.trim(),
              'leaderIdNumber': _leaderIdCtrl.text.trim(),
              'contactPhone': _contactPhoneCtrl.text.trim(),
              'province': _province,
              'communes': communes,
              'memberCount': _memberCount,
              'vehicles': _vehiclesCtrl.text.trim(),
              'supplies': _suppliesCtrl.text.trim(),
              'capabilities': _capabilitiesCtrl.text.trim(),
            };
      final res = await reliefRepository.updateMyTeam(payload);
      if (!mounted) return;
      setState(() {
        _status = (res['status'] ?? _status).toString();
        _reviewReason = (res['reviewReason'] ?? '').toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã cập nhật thông tin đội cứu hộ.'),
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

  Future<void> _pickAndUploadDocument() async {
    if (_documents.length >= 20) {
      showFailure(context, 'Mỗi hồ sơ chỉ tải lên tối đa 20 tệp minh chứng.');
      return;
    }
    final picker = ImagePicker();
    XFile? file;
    try {
      file = await picker.pickImage(source: ImageSource.gallery);
    } on PlatformException catch (e) {
      if (!mounted) return;
      final code = e.code.toLowerCase();
      if (code.contains('denied') || code.contains('permission')) {
        await PermissionHelper.showOpenSettingsDialog(
          context,
          title: 'Cần quyền truy cập ảnh',
          message:
              'Ứng dụng cần quyền đọc ảnh để chọn giấy tờ xác minh đội cứu hộ. Hãy mở Cài đặt để cấp quyền.',
        );
      } else {
        showFailure(context, 'Không mở được thư viện ảnh. Hãy thử lại.');
      }
      return;
    } catch (_) {
      if (mounted) {
        showFailure(context, 'Không mở được thư viện ảnh. Hãy thử lại.');
      }
      return;
    }
    if (file == null || !mounted) return;

    final titleCtrl = TextEditingController(text: 'Giấy tờ xác minh đội');
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tên giấy tờ minh chứng'),
        content: TextField(
          controller: titleCtrl,
          decoration: const InputDecoration(hintText: 'VD: Bằng lái ca-nô'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, titleCtrl.text.trim()),
            child: const Text('Tải lên'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || !mounted) return;

    setState(() => _uploadingDoc = true);
    try {
      final bytes = await file.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) {
        if (mounted) showFailure(context, 'Tệp vượt quá giới hạn 50 MB.');
        return;
      }
      final doc = await reliefRepository.uploadTeamDocument(
        title: title,
        filename: file.name,
        bytes: bytes,
      );
      if (!mounted) return;
      setState(() => _documents.add(doc));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã tải tệp minh chứng lên máy chủ.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _uploadingDoc = false);
    }
  }

  Future<void> _deleteDocument(String docId) async {
    try {
      await reliefRepository.deleteTeamDocument(docId);
      if (!mounted) return;
      setState(() => _documents.removeWhere((d) => d['id'] == docId));
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _previewDocument(Map<String, dynamic> doc) async {
    if (doc['mimeType'] == 'application/pdf') {
      showFailure(context, 'Tệp PDF "${doc['originalName']}" đã lưu trên máy chủ.');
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

  String _statusLabel(String s) => switch (s) {
    'approved' => 'Đã phê duyệt hoạt động',
    'rejected' => 'Hồ sơ bị từ chối — vui lòng cập nhật và lưu lại',
    'suspended' => 'Đội đang bị tạm đình chỉ',
    _ => 'Đang chờ quản trị viên xét duyệt',
  };

  Color _statusBg(String s) => switch (s) {
    'approved' => AppColors.successContainer,
    'rejected' || 'suspended' => AppColors.dangerContainer,
    _ => AppColors.warningContainer,
  };

  Color _statusFg(String s) => switch (s) {
    'approved' => AppColors.success,
    'rejected' || 'suspended' => AppColors.danger,
    _ => AppColors.warning,
  };

  @override
  Widget build(BuildContext context) {
    final suspended = _status == 'suspended';
    final approved = _status == 'approved';
    final canEditOperations = !suspended && !_offline;
    final canEditPending = !suspended && !_offline;
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Hồ sơ đội cứu hộ',
        showBackButton: false,
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_loading) const LinearProgressIndicator(),
              if (_offline) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningContainer,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.warningBorder),
                  ),
                  child: Text(
                    'Chế độ ngoại tuyến — Chỉ xem thông tin đã lưu.',
                    style: AppTypography.bodyMedium.copyWith(
                      color: AppColors.warning,
                    ),
                  ),
                ),
              ],
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _statusBg(_status),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _statusFg(_status)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _statusLabel(_status),
                      style: AppTypography.cardTitle.copyWith(
                        color: _statusFg(_status),
                      ),
                    ),
                    if (_reviewReason.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Lý do từ quản trị viên: $_reviewReason',
                        style: AppTypography.body,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              if (approved) ...[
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
                      Text('Thông tin đội', style: AppTypography.cardTitle),
                      const SizedBox(height: 12),
                      _infoRow('Tên đội', _teamNameCtrl.text),
                      const Divider(height: 16, color: AppColors.borderSubtle),
                      _infoRow('Người phụ trách', _leaderNameCtrl.text),
                      const Divider(height: 16, color: AppColors.borderSubtle),
                      _infoRow('Số điện thoại liên hệ', _contactPhoneCtrl.text),
                      const Divider(height: 16, color: AppColors.borderSubtle),
                      _infoRow('Tỉnh / Thành phố', _province),
                      if (_communesCtrl.text.trim().isNotEmpty) ...[
                        const Divider(height: 16, color: AppColors.borderSubtle),
                        _infoRow('Khu vực hoạt động', _communesCtrl.text.trim()),
                      ],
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
                      Text('Cập nhật lực lượng & phương tiện', style: AppTypography.cardTitle),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text('Số thành viên: $_memberCount', style: AppTypography.bodyMedium),
                          ),
                          IconButton(
                            onPressed: canEditOperations && _memberCount > 1
                                ? () => setState(() => _memberCount--)
                                : null,
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          IconButton(
                            onPressed: canEditOperations && _memberCount < 500
                                ? () => setState(() => _memberCount++)
                                : null,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                      _field('Phương tiện', _vehiclesCtrl, enabled: canEditOperations),
                      const SizedBox(height: 10),
                      _field('Vật tư & Trang thiết bị', _suppliesCtrl, enabled: canEditOperations),
                      const SizedBox(height: 10),
                      _field('Năng lực chuyên môn', _capabilitiesCtrl, enabled: canEditOperations),
                      const SizedBox(height: 16),
                      AppButton(
                        text: 'Lưu thay đổi',
                        isLoading: _saving,
                        onPressed: canEditOperations ? _saveProfile : null,
                      ),
                    ],
                  ),
                ),
              ] else ...[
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
                      Text('Thông tin & Năng lực đội', style: AppTypography.cardTitle),
                      const SizedBox(height: 12),
                      _field('Tên đội', _teamNameCtrl, enabled: canEditPending),
                      const SizedBox(height: 10),
                      _field('Người phụ trách', _leaderNameCtrl, enabled: canEditPending),
                      const SizedBox(height: 10),
                      _field('Số điện thoại liên hệ', _contactPhoneCtrl, enabled: canEditPending),
                      const SizedBox(height: 10),
                      Text('Tỉnh / Thành phố', style: AppTypography.secondaryMedium),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        initialValue: _province,
                        isExpanded: true,
                        items: vietnamProvinces
                            .map(
                              (p) => DropdownMenuItem(
                                value: p,
                                child: Text(p, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: !canEditPending
                            ? null
                            : (v) {
                                if (v != null) setState(() => _province = v);
                              },
                      ),
                      const SizedBox(height: 10),
                      _field('Xã / Phường hoạt động', _communesCtrl, enabled: canEditPending),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text('Số thành viên: $_memberCount', style: AppTypography.bodyMedium),
                          ),
                          IconButton(
                            onPressed: canEditPending && _memberCount > 1
                                ? () => setState(() => _memberCount--)
                                : null,
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          IconButton(
                            onPressed: canEditPending && _memberCount < 500
                                ? () => setState(() => _memberCount++)
                                : null,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                      _field('Phương tiện', _vehiclesCtrl, enabled: canEditPending),
                      const SizedBox(height: 10),
                      _field('Vật tư & Trang thiết bị', _suppliesCtrl, enabled: canEditPending),
                      const SizedBox(height: 10),
                      _field('Năng lực chuyên môn', _capabilitiesCtrl, enabled: canEditPending),
                      const SizedBox(height: 16),
                      AppButton(
                        text: _status == 'rejected'
                            ? 'Cập nhật và gửi duyệt lại'
                            : 'Lưu thông tin đội',
                        isLoading: _saving,
                        onPressed: canEditPending ? _saveProfile : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                Material(
                  color: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tài liệu xác minh (${_documents.length}/20 tệp, ≤ 50 MB/tệp)',
                          style: AppTypography.cardTitle,
                        ),
                        const SizedBox(height: 10),
                        if (_documents.isEmpty)
                          Text('Chưa có tệp minh chứng nào.', style: AppTypography.secondary),
                        for (final doc in _documents)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              doc['mimeType'] == 'application/pdf'
                                  ? Icons.picture_as_pdf
                                  : Icons.image_outlined,
                              color: AppColors.primary,
                            ),
                            title: Text(doc['title'] ?? ''),
                            subtitle: Text(
                              '${doc['originalName']} • ${((doc['byteLength'] ?? 0) / 1024).ceil()} KB',
                            ),
                            onTap: () => _previewDocument(doc),
                            trailing: suspended
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                                    onPressed: () => _deleteDocument(doc['id']),
                                  ),
                          ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: suspended || _uploadingDoc ? null : _pickAndUploadDocument,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.upload_file),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _uploadingDoc ? 'Đang tải...' : 'Tải ảnh/giấy tờ xác minh',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),

              AppButton(
                text: 'Liên hệ góp ý ($teamSupportEmail)',
                icon: Icons.email_outlined,
                variant: AppButtonVariant.outlined,
                onPressed: () => showSupportEmailDialog(context),
              ),
              const SizedBox(height: 12),

              AppButton(
                text: 'Đổi mật khẩu',
                icon: Icons.lock_outline,
                variant: AppButtonVariant.secondary,
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const A06ChangePasswordScreen(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              AppButton(
                text: 'Đăng xuất',
                variant: AppButtonVariant.secondary,
                onPressed: () => signOut(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.secondary),
        const SizedBox(height: 2),
        Text(value.trim().isEmpty ? '—' : value.trim(), style: AppTypography.bodyMedium),
      ],
    );
  }

  Widget _field(String label, TextEditingController ctrl, {bool enabled = true}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.secondaryMedium),
        const SizedBox(height: 4),
        TextField(
          controller: ctrl,
          enabled: enabled,
          style: AppTypography.body,
        ),
      ],
    );
  }
}
