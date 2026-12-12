import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';

class A04OtpVerificationScreen extends StatefulWidget {
  final String phoneNumber;
  final String userRole; // 'citizen' or 'rescue'
  final String nextAction; // 'register' or 'forgot_password'
  final int initialResendAfterSeconds;

  const A04OtpVerificationScreen({
    super.key,
    required this.phoneNumber,
    this.userRole = 'citizen',
    this.nextAction = 'register',
    this.initialResendAfterSeconds = 60,
  });

  @override
  State<A04OtpVerificationScreen> createState() =>
      _A04OtpVerificationScreenState();
}

class _A04OtpVerificationScreenState extends State<A04OtpVerificationScreen> {
  final List<TextEditingController> _otpControllers = List.generate(
    6,
    (_) => TextEditingController(),
  );
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  late int _countdown;
  Timer? _timer;
  bool _isVerifying = false;
  bool _isResending = false;
  bool _obscurePassword = true;
  String? _statusMessage;

  bool get _isRecovery => widget.nextAction == 'forgot_password';

  @override
  void initState() {
    super.initState();
    _startCountdown(widget.initialResendAfterSeconds);
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    _countdown = seconds > 0 ? seconds : 0;
    if (_countdown == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdown <= 1) {
        timer.cancel();
        setState(() => _countdown = 0);
      } else {
        setState(() => _countdown--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (var c in _otpControllers) {
      c.dispose();
    }
    for (var f in _focusNodes) {
      f.dispose();
    }
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _resendOtp() async {
    if (_isResending || _countdown > 0) return;
    setState(() {
      _isResending = true;
      _statusMessage = null;
    });
    try {
      final res = await reliefRepository.resendOtp(
        widget.phoneNumber,
        _isRecovery ? 'reset_password' : 'register',
      );
      if (!mounted) return;
      final wait = (res['resendAfterSeconds'] as num?)?.toInt() ?? 60;
      _startCountdown(wait);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã gửi lại mã OTP mới.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (error) {
      if (!mounted) return;
      setState(() => _statusMessage = error.message);
      showFailure(context, error.message);
    } catch (error) {
      if (mounted) showFailure(context, error);
    } finally {
      if (mounted) setState(() => _isResending = false);
    }
  }

  Future<void> _verifyOtp() async {
    final otp = _otpControllers.map((c) => c.text.trim()).join();
    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      showFailure(context, 'Vui lòng nhập đủ 6 chữ số mã OTP.');
      return;
    }

    if (_isRecovery) {
      final newPass = _newPasswordController.text;
      final confirm = _confirmPasswordController.text;
      if (newPass.length < 8) {
        showFailure(context, 'Mật khẩu mới phải có ít nhất 8 ký tự.');
        return;
      }
      if (newPass != confirm) {
        showFailure(context, 'Mật khẩu xác nhận không khớp.');
        return;
      }
    }

    setState(() {
      _isVerifying = true;
      _statusMessage = null;
    });
    try {
      if (_isRecovery) {
        await reliefRepository.confirmPasswordRecovery(
          widget.phoneNumber,
          otp,
          _newPasswordController.text,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã đặt lại mật khẩu thành công. Vui lòng đăng nhập.'),
            backgroundColor: AppColors.primary,
          ),
        );
        Navigator.of(context).pop(true);
      } else {
        await reliefRepository.verifyOtp(widget.phoneNumber, otp);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Xác minh số điện thoại thành công. Vui lòng đăng nhập.'),
            backgroundColor: AppColors.primary,
          ),
        );
        Navigator.of(context).pop(true);
      }
    } on ApiFailure catch (error) {
      if (!mounted) return;
      setState(() => _statusMessage = error.message);
      showFailure(context, error.message);
    } catch (error) {
      if (mounted) showFailure(context, error);
    } finally {
      if (mounted) setState(() => _isVerifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: _isRecovery ? 'Đặt lại mật khẩu' : 'Xác minh số điện thoại',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(false),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    color: AppColors.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.mark_email_read_outlined,
                    color: AppColors.primary,
                    size: 34,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Nhập mã xác minh',
                  style: AppTypography.pageTitle.copyWith(fontSize: 22),
                ),
                const SizedBox(height: 8),
                Text(
                  'Nhập mã OTP gồm 6 chữ số đã gửi tới số:',
                  textAlign: TextAlign.center,
                  style: AppTypography.secondary,
                ),
                const SizedBox(height: 4),
                Text(
                  widget.phoneNumber,
                  style: AppTypography.cardTitle.copyWith(
                    color: AppColors.primaryDark,
                  ),
                ),
                const SizedBox(height: 24),

                // 6 OTP Digit input boxes
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(6, (index) {
                    return SizedBox(
                      width: 46,
                      height: 56,
                      child: TextField(
                        controller: _otpControllers[index],
                        focusNode: _focusNodes[index],
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        maxLength: 1,
                        style: AppTypography.pageTitle.copyWith(fontSize: 22),
                        decoration: InputDecoration(
                          counterText: '',
                          contentPadding: EdgeInsets.zero,
                          filled: true,
                          fillColor: AppColors.surface,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onChanged: (val) {
                          if (val.isNotEmpty && index < 5) {
                            _focusNodes[index + 1].requestFocus();
                          } else if (val.isEmpty && index > 0) {
                            _focusNodes[index - 1].requestFocus();
                          }
                        },
                      ),
                    );
                  }),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.dangerContainer,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.danger),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: AppTypography.secondary.copyWith(
                        color: AppColors.danger,
                      ),
                    ),
                  ),
                ],
                if (_isRecovery) ...[
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Mật khẩu mới',
                      style: AppTypography.secondaryMedium,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _newPasswordController,
                    obscureText: _obscurePassword,
                    style: AppTypography.body,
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
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Xác nhận mật khẩu mới',
                      style: AppTypography.secondaryMedium,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _confirmPasswordController,
                    obscureText: _obscurePassword,
                    style: AppTypography.body,
                    decoration: const InputDecoration(
                      hintText: 'Nhập lại mật khẩu mới',
                      prefixIcon: Icon(Icons.lock_outline),
                    ),
                  ),
                ],
                const SizedBox(height: 20),

                // Resend Countdown
                if (_countdown > 0)
                  Text(
                    'Gửi lại mã sau $_countdown giây',
                    style: AppTypography.secondaryMedium.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  )
                else
                  TextButton.icon(
                    onPressed: _isResending ? null : _resendOtp,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(_isResending ? 'Đang gửi...' : 'Gửi lại mã'),
                  ),
                const SizedBox(height: 20),

                // Verify Button
                AppButton(
                  text: _isRecovery ? 'Đặt lại mật khẩu' : 'Xác nhận',
                  isLoading: _isVerifying,
                  onPressed: _verifyOtp,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
