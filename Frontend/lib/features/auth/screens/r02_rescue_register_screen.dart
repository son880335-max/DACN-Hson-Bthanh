import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/data/vietnam_regions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';
import 'a04_otp_verification_screen.dart';

class R02RescueRegisterScreen extends StatefulWidget {
  const R02RescueRegisterScreen({super.key});

  @override
  State<R02RescueRegisterScreen> createState() =>
      _R02RescueRegisterScreenState();
}

class _R02RescueRegisterScreenState extends State<R02RescueRegisterScreen> {
  final _teamNameController = TextEditingController();
  final _leaderNameController = TextEditingController();
  final _leaderIdCardController = TextEditingController();
  final _phoneController = TextEditingController();
  final _contactPhoneController = TextEditingController();
  final _communesController = TextEditingController();
  final _vehiclesController = TextEditingController();
  final _suppliesController = TextEditingController();
  final _capabilitiesController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  String _selectedProvince = vietnamProvinces.first;
  int _membersCount = 4;
  bool _agreedToRegulations = false;
  bool _obscurePassword = true;
  bool _isLoading = false;

  @override
  void dispose() {
    _teamNameController.dispose();
    _leaderNameController.dispose();
    _leaderIdCardController.dispose();
    _phoneController.dispose();
    _contactPhoneController.dispose();
    _communesController.dispose();
    _vehiclesController.dispose();
    _suppliesController.dispose();
    _capabilitiesController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  List<String> _parseCommunes() => _communesController.text
      .split(RegExp(r'[,;\n]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  Future<void> _submitRegistration() async {
    final teamName = _teamNameController.text.trim();
    final leaderName = _leaderNameController.text.trim();
    final phone = _phoneController.text.trim();
    final contactPhone = _contactPhoneController.text.trim().isEmpty
        ? phone
        : _contactPhoneController.text.trim();
    final communes = _parseCommunes();
    final password = _passwordController.text;
    final confirm = _confirmPasswordController.text;

    if (teamName.length < 2) {
      showFailure(context, 'Tên đội cứu hộ cần ít nhất 2 ký tự.');
      return;
    }
    if (leaderName.length < 2) {
      showFailure(context, 'Họ tên người phụ trách cần ít nhất 2 ký tự.');
      return;
    }
    if (phone.isEmpty) {
      showFailure(context, 'Vui lòng nhập số điện thoại đăng nhập.');
      return;
    }
    final idNum = _leaderIdCardController.text.trim();
    if (idNum.isNotEmpty && !RegExp(r'^\d{9}$|^\d{12}$').hasMatch(idNum)) {
      showFailure(context, 'Số CMND/CCCD nếu nhập phải gồm đúng 9 hoặc 12 chữ số.');
      return;
    }
    if (communes.isEmpty) {
      showFailure(context, 'Vui lòng nhập ít nhất một xã/phường hoạt động.');
      return;
    }
    if (password.length < 8) {
      showFailure(context, 'Mật khẩu phải có ít nhất 8 ký tự.');
      return;
    }
    if (password != confirm) {
      showFailure(context, 'Mật khẩu xác nhận không khớp.');
      return;
    }
    if (!_agreedToRegulations) {
      showFailure(
        context,
        'Vui lòng xác nhận cam kết thông tin trước khi gửi hồ sơ.',
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final res = await reliefRepository.registerTeam({
        'phone': phone,
        'password': password,
        'teamName': teamName,
        'leaderName': leaderName,
        'leaderIdNumber': _leaderIdCardController.text.trim(),
        'contactPhone': contactPhone,
        'province': _selectedProvince,
        'communes': communes,
        'memberCount': _membersCount,
        'vehicles': _vehiclesController.text.trim(),
        'supplies': _suppliesController.text.trim(),
        'capabilities': _capabilitiesController.text.trim(),
      });
      if (!mounted) return;
      if (res['verification'] == 'verified') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Đã nộp hồ sơ đội cứu hộ. Hãy đăng nhập để tải tài liệu xác minh và theo dõi phê duyệt.',
            ),
            backgroundColor: AppColors.primary,
          ),
        );
        Navigator.of(context).pop();
      } else if (res['resendAfterSeconds'] != null) {
        final verified = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => A04OtpVerificationScreen(
              phoneNumber: phone,
              userRole: 'rescue',
              nextAction: 'register',
              initialResendAfterSeconds: (res['resendAfterSeconds'] as num)
                  .toInt(),
            ),
          ),
        );
        if (verified == true && mounted) {
          Navigator.of(context).pop();
        }
      } else {
        showFailure(context, 'Hệ thống xác minh số điện thoại tạm thời chưa sẵn sàng.');
      }
    } on ApiFailure catch (error) {
      if (mounted) showFailure(context, error.message);
    } catch (error) {
      if (mounted) showFailure(context, error);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Đăng ký đội cứu hộ',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 4),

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
                      Text('1. Thông tin đội', style: AppTypography.cardTitle),
                      const SizedBox(height: 12),
                      _field(
                        'Tên đội cứu hộ *',
                        _teamNameController,
                        'VD: Đội Cứu trợ Hương Thủy',
                        Icons.groups_outlined,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Người phụ trách *',
                        _leaderNameController,
                        'VD: Lê Văn Bình',
                        Icons.person_outline,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Số CCCD người phụ trách (tùy chọn)',
                        _leaderIdCardController,
                        'VD: 001092004882',
                        Icons.badge_outlined,
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Số điện thoại đăng nhập *',
                        _phoneController,
                        'VD: 0983234567',
                        Icons.phone_outlined,
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Số điện thoại liên hệ khẩn cấp (nếu khác)',
                        _contactPhoneController,
                        'Để trống nếu dùng chung SĐT đăng nhập',
                        Icons.call_outlined,
                        keyboardType: TextInputType.phone,
                      ),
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
                        '2. Địa bàn & Năng lực',
                        style: AppTypography.cardTitle,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Tỉnh / Thành phố hoạt động *',
                        style: AppTypography.secondaryMedium,
                      ),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        initialValue: _selectedProvince,
                        isExpanded: true,
                        items: vietnamProvinces
                            .map(
                              (p) => DropdownMenuItem(
                                value: p,
                                child: Text(p, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedProvince = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Xã / Phường / Khu vực phụ trách (cách nhau bằng dấu phẩy) *',
                        _communesController,
                        'VD: Xã Nam Phương Tiến, Xã Tân Tiến',
                        Icons.location_on_outlined,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Số thành viên tham gia',
                        style: AppTypography.secondaryMedium,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          IconButton(
                            onPressed: _membersCount > 1
                                ? () => setState(() => _membersCount--)
                                : null,
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          Text(
                            '$_membersCount người',
                            style: AppTypography.bodyMedium,
                          ),
                          IconButton(
                            onPressed: _membersCount < 500
                                ? () => setState(() => _membersCount++)
                                : null,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _field(
                        'Phương tiện của đội',
                        _vehiclesController,
                        'VD: 02 xuồng máy 25HP, 01 xe bán tải',
                        Icons.directions_boat_outlined,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Vật tư & Trang thiết bị',
                        _suppliesController,
                        'VD: 12 áo phao, 02 túi y tế chống nước',
                        Icons.inventory_2_outlined,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'Năng lực chuyên môn',
                        _capabilitiesController,
                        'VD: Sơ tán lũ sâu, sơ cấp cứu, cứu đuối',
                        Icons.health_and_safety_outlined,
                      ),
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
                      Text('3. Mật khẩu', style: AppTypography.cardTitle),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        decoration: InputDecoration(
                          hintText: 'Tối thiểu 8 ký tự',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_off
                                  : Icons.visibility,
                            ),
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _confirmPasswordController,
                        obscureText: _obscurePassword,
                        decoration: const InputDecoration(
                          hintText: 'Nhập lại mật khẩu',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: _agreedToRegulations,
                        activeColor: AppColors.primary,
                        onChanged: (val) =>
                            setState(() => _agreedToRegulations = val ?? false),
                      ),
                      Expanded(
                        child: Text(
                          'Tôi xác nhận thông tin đã khai là trung thực. Hồ sơ sẽ được quản trị viên kiểm tra trước khi đội được cấp quyền nhận nhiệm vụ.',
                          style: AppTypography.secondary.copyWith(
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                AppButton(
                  text: 'Gửi hồ sơ đăng ký',
                  icon: Icons.send,
                  isLoading: _isLoading,
                  onPressed: _agreedToRegulations ? _submitRegistration : null,
                ),
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Đã có tài khoản? Đăng nhập'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController ctrl,
    String hint,
    IconData icon, {
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.secondaryMedium),
        const SizedBox(height: 6),
        TextField(
          controller: ctrl,
          keyboardType: keyboardType,
          style: AppTypography.body,
          decoration: InputDecoration(hintText: hint, prefixIcon: Icon(icon)),
        ),
      ],
    );
  }
}
