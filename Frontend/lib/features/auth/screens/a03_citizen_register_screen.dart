import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../citizen/screens/c21_data_privacy_screen.dart';
import 'a04_otp_verification_screen.dart';

class A03CitizenRegisterScreen extends StatefulWidget {
  final bool returnResultOnSuccess;

  const A03CitizenRegisterScreen({
    super.key,
    this.returnResultOnSuccess = false,
  });

  @override
  State<A03CitizenRegisterScreen> createState() =>
      _A03CitizenRegisterScreenState();
}

class _A03CitizenRegisterScreenState extends State<A03CitizenRegisterScreen> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _addressController = TextEditingController();
  bool _obscurePassword = true;
  bool _consentAgreed = false;
  bool _isLoading = false;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _proceedToOtp() async {
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    final password = _passwordController.text;
    final confirm = _confirmPasswordController.text;

    if (name.length < 2) {
      showFailure(context, 'Họ và tên cần ít nhất 2 ký tự.');
      return;
    }
    if (phone.isEmpty) {
      showFailure(context, 'Vui lòng nhập số điện thoại.');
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
    if (!_consentAgreed) {
      showFailure(
        context,
        'Vui lòng đồng ý Chính sách bảo vệ dữ liệu cá nhân trước khi đăng ký.',
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final res = await reliefRepository.register(
        phone,
        name,
        password,
        consentVersion: '2026.1',
      );
      if (!mounted) return;
      if (res['verification'] == 'verified') {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đăng ký thành công. Vui lòng đăng nhập.'),
            backgroundColor: AppColors.primary,
          ),
        );
        Navigator.of(context).pop(widget.returnResultOnSuccess ? phone : null);
      } else if (res['resendAfterSeconds'] != null) {
        final resendAfter = (res['resendAfterSeconds'] as num).toInt();
        final verified = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => A04OtpVerificationScreen(
              phoneNumber: phone,
              userRole: 'citizen',
              nextAction: 'register',
              initialResendAfterSeconds: resendAfter,
            ),
          ),
        );
        if (verified == true && mounted) {
          Navigator.of(context).pop(widget.returnResultOnSuccess ? phone : null);
        }
      } else {
        showFailure(context, 'Hệ thống xác minh số điện thoại tạm thời chưa sẵn sàng.');
      }
    } on ApiFailure catch (error) {
      if (!mounted) return;
      if (error.status == 503 || error.code == 'SMS_PROVIDER_NOT_CONFIGURED') {
        showFailure(context, 'Hệ thống xác minh số điện thoại tạm thời chưa sẵn sàng.');
      } else {
        showFailure(context, error.message);
      }
    } catch (_) {
      if (mounted) {
        showFailure(context, 'Đăng ký không thành công. Vui lòng thử lại.');
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Đăng ký tài khoản',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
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
                      Text('Thông tin cá nhân', style: AppTypography.cardTitle),
                      const SizedBox(height: 14),

                      Text('Họ và tên', style: AppTypography.secondaryMedium),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _nameController,
                        style: AppTypography.body,
                        decoration: const InputDecoration(
                          hintText: 'VD: Nguyễn Văn An',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                      ),
                      const SizedBox(height: 14),

                      Text(
                        'Số điện thoại',
                        style: AppTypography.secondaryMedium,
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        style: AppTypography.body,
                        decoration: const InputDecoration(
                          hintText: 'VD: 0912 345 678',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                      ),
                      const SizedBox(height: 14),

                      Text(
                        'Địa chỉ cư trú',
                        style: AppTypography.secondaryMedium,
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _addressController,
                        style: AppTypography.body,
                        decoration: const InputDecoration(
                          hintText: 'Nhập địa chỉ nơi bạn đang sống',
                          prefixIcon: Icon(Icons.location_on_outlined),
                        ),
                      ),
                      const SizedBox(height: 14),

                      Text('Mật khẩu', style: AppTypography.secondaryMedium),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        style: AppTypography.body,
                        decoration: InputDecoration(
                          hintText: 'Tạo mật khẩu',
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
                      const SizedBox(height: 14),

                      Text(
                        'Xác nhận mật khẩu',
                        style: AppTypography.secondaryMedium,
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _confirmPasswordController,
                        obscureText: _obscurePassword,
                        style: AppTypography.body,
                        decoration: const InputDecoration(
                          hintText: 'Nhập lại mật khẩu vừa đặt',
                          prefixIcon: Icon(Icons.lock_outline),
                        ),
                      ),
                      const SizedBox(height: 16),

                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.canvas,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Checkbox(
                                  value: _consentAgreed,
                                  activeColor: AppColors.primary,
                                  onChanged: (v) => setState(
                                    () => _consentAgreed = v ?? false,
                                  ),
                                ),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(
                                      'Tôi đồng ý Chính sách bảo vệ dữ liệu cá nhân (Luật BVDLCN 2025, phiên bản 2026.1) để xác thực tài khoản và phục vụ liên lạc cứu trợ.',
                                      style: AppTypography.secondaryMedium,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const C21DataPrivacyScreen(),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.privacy_tip_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Xem Chính sách bảo vệ dữ liệu cá nhân',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      AppButton(
                        text: 'Tiếp tục',
                        icon: Icons.arrow_forward,
                        isLoading: _isLoading,
                        onPressed: _proceedToOtp,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Đã có tài khoản? ', style: AppTypography.secondary),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Đăng nhập',
                        style: AppTypography.secondaryMedium.copyWith(
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
