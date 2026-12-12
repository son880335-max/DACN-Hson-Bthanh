import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';
import '../../citizen/screens/citizen_shell_screen.dart';
import '../../rescue/screens/rescue_shell_screen.dart';
import 'a03_citizen_register_screen.dart';
import 'a05_forgot_password_screen.dart';
import 'r02_rescue_register_screen.dart';

class A02CitizenLoginScreen extends StatefulWidget {
  final bool returnResultOnSuccess;
  final String? initialPhone;
  final bool allowRoleSwitch;
  final String initialRole; // 'citizen' or 'rescue'

  const A02CitizenLoginScreen({
    super.key,
    this.returnResultOnSuccess = false,
    this.initialPhone,
    this.allowRoleSwitch = false,
    this.initialRole = 'citizen',
  });

  @override
  State<A02CitizenLoginScreen> createState() => _A02CitizenLoginScreenState();
}

class _A02CitizenLoginScreenState extends State<A02CitizenLoginScreen> {
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  late String _selectedRole;
  bool _obscurePassword = true;
  bool _isLoading = false;

  bool get _isRescue => _selectedRole == 'rescue';

  @override
  void initState() {
    super.initState();
    _selectedRole = widget.initialRole == 'rescue' ? 'rescue' : 'citizen';
    if (widget.initialPhone != null && widget.initialPhone!.isNotEmpty) {
      _phoneController.text = widget.initialPhone!;
    }
  }

  Future<void> _login() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    try {
      await reliefRepository.login(
        _phoneController.text,
        _passwordController.text,
        _selectedRole,
      );
      if (!mounted) return;
      if (_isRescue) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const RescueShellScreen()),
          (_) => false,
        );
        return;
      }
      if (widget.returnResultOnSuccess) {
        Navigator.of(context).pop(true);
        return;
      }
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const CitizenShellScreen()),
        (_) => false,
      );
    } catch (error) {
      if (mounted) {
        showFailure(context, error);
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: const AppHeader(title: 'Đăng nhập'),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.allowRoleSwitch) ...[
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<String>(
                        value: 'citizen',
                        label: Text('Người dân'),
                      ),
                      ButtonSegment<String>(
                        value: 'rescue',
                        label: Text('Đội cứu hộ'),
                      ),
                    ],
                    selected: {_selectedRole},
                    onSelectionChanged: (selection) {
                      setState(() => _selectedRole = selection.first);
                    },
                  ),
                  const SizedBox(height: 16),
                ],

                // Header card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: AppColors.primaryContainer,
                        child: Icon(
                          _isRescue ? Icons.directions_boat : Icons.person,
                          color: AppColors.primary,
                          size: 32,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _isRescue ? 'Đội cứu hộ' : 'Người dân',
                        style: AppTypography.cardTitle,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isRescue
                            ? 'Đăng nhập bằng số điện thoại đã đăng ký cho đội cứu hộ.'
                            : 'Dùng số điện thoại đã đăng ký để đăng nhập.',
                        style: AppTypography.secondary,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // Phone Input
                Text('Số điện thoại', style: AppTypography.bodyMedium),
                const SizedBox(height: 6),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  style: AppTypography.body,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(
                      Icons.phone_android,
                      color: AppColors.textSecondary,
                    ),
                    hintText: 'Nhập số điện thoại đã đăng ký',
                  ),
                ),

                const SizedBox(height: 16),

                // Password Input
                Text('Mật khẩu', style: AppTypography.bodyMedium),
                const SizedBox(height: 6),
                TextField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  style: AppTypography.body,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(
                      Icons.lock_outline,
                      color: AppColors.textSecondary,
                    ),
                    hintText: 'Nhập mật khẩu',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                        color: AppColors.textSecondary,
                      ),
                      onPressed: () {
                        setState(() => _obscurePassword = !_obscurePassword);
                      },
                    ),
                  ),
                ),

                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => A05ForgotPasswordScreen(
                            userRole: _selectedRole,
                          ),
                        ),
                      );
                    },
                    child: Text(
                      'Quên mật khẩu?',
                      style: AppTypography.secondaryMedium.copyWith(
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // Login Button
                AppButton(
                  text: 'Đăng nhập',
                  isLoading: _isLoading,
                  onPressed: _login,
                ),

                const SizedBox(height: 12),

                // Register Link
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _isRescue ? 'Chưa đăng ký đội? ' : 'Chưa có tài khoản? ',
                      style: AppTypography.secondary,
                    ),
                    TextButton(
                      onPressed: () async {
                        if (_isRescue) {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const R02RescueRegisterScreen(),
                            ),
                          );
                          return;
                        }
                        final registeredPhone =
                            await Navigator.of(context).push<String>(
                          MaterialPageRoute(
                            builder: (_) => A03CitizenRegisterScreen(
                              returnResultOnSuccess:
                                  widget.returnResultOnSuccess,
                            ),
                          ),
                        );
                        if (registeredPhone != null &&
                            registeredPhone.isNotEmpty &&
                            mounted) {
                          _phoneController.text = registeredPhone;
                        }
                      },
                      child: Text(
                        _isRescue ? 'Đăng ký đội cứu hộ' : 'Đăng ký',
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
