import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';

class C15SmsRequestScreen extends StatefulWidget {
  const C15SmsRequestScreen({super.key});

  @override
  State<C15SmsRequestScreen> createState() => _C15SmsRequestScreenState();
}

class _C15SmsRequestScreenState extends State<C15SmsRequestScreen> {
  static const _defaultGatewayPhone = String.fromEnvironment(
    'SMS_GATEWAY_PHONE',
    defaultValue: '',
  );
  static const _cachedGatewayKey = 'cached-sms-gateway-phone';
  static const _storage = FlutterSecureStorage();

  String _urgencyCode = 'KC'; // KC: Khẩn cấp, CA: Cao, TB: Trung bình
  int _peopleCount = 1;
  final Set<String> _selectedNeeds = {'CUU HO'};
  final _pinController = TextEditingController();
  final _situationController = TextEditingController();

  String _gatewayPhone = _defaultGatewayPhone;
  bool _requirePin = false;
  bool _hasSmsPin = false;

  static const _needOptions = <String, String>{
    'CUU HO': 'Cứu hộ / Sơ tán',
    'THUC PHAM': 'Thực phẩm',
    'NUOC UONG': 'Nước uống',
    'THUOC MEN': 'Thuốc men',
  };

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _pinController.dispose();
    _situationController.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    try {
      final cached = await _storage.read(key: _cachedGatewayKey);
      if (cached != null && cached.trim().isNotEmpty && mounted) {
        setState(() => _gatewayPhone = cached.trim());
      }
    } catch (_) {}

    if (!reliefRepository.signedIn) return;
    try {
      final cfg = await reliefRepository.smsConfig();
      if (!mounted) return;
      final serverGateway = (cfg['gatewayPhone'] ?? '').toString().trim();
      final resolvedGateway = serverGateway.isNotEmpty
          ? serverGateway
          : _gatewayPhone;
      if (serverGateway.isNotEmpty) {
        try {
          await _storage.write(key: _cachedGatewayKey, value: serverGateway);
        } catch (_) {}
      }
      setState(() {
        _gatewayPhone = resolvedGateway;
        _requirePin = cfg['requirePin'] != false;
        _hasSmsPin = cfg['hasSmsPin'] == true;
      });
    } catch (_) {
      // Offline fallback uses cached or compile-time gateway phone.
    }
  }

  String _foldAscii(String input) {
    const from =
        'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
        'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
    const to =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
        'AAAAAAAAAAAAAAAAAEEEEEEEEEEEIIIIIOOOOOOOOOOOOOOOOOUUUUUUUUUUUYYYYYD';
    var out = input;
    for (var i = 0; i < from.length; i++) {
      out = out.replaceAll(from[i], to[i]);
    }
    return out;
  }

  String get _generatedSmsBody {
    final pin = _pinController.text.trim();
    final needs = _selectedNeeds.isEmpty ? 'CUU HO' : _selectedNeeds.join(', ');
    final rawDesc = _foldAscii(_situationController.text.trim());
    final desc = rawDesc.isEmpty ? '<MO_TA_TINH_TRANG>' : rawDesc;
    if (_requirePin || pin.isNotEmpty) {
      final pinToken = pin.isEmpty ? '<PIN>' : pin;
      return 'CUUTRO $pinToken $_urgencyCode $_peopleCount $needs | $desc';
    }
    return 'CUUTRO $_urgencyCode $_peopleCount $needs | $desc';
  }

  bool _validateInputs() {
    if (_requirePin && !RegExp(r'^\d{4,6}$').hasMatch(_pinController.text.trim())) {
      showFailure(context, 'Vui lòng nhập mã PIN SMS gồm 4 đến 6 chữ số.');
      return false;
    }
    if (_selectedNeeds.isEmpty) {
      showFailure(context, 'Vui lòng chọn ít nhất 1 loại hỗ trợ.');
      return false;
    }
    if (_situationController.text.trim().length < 5) {
      showFailure(
        context,
        'Vui lòng nhập mô tả sơ qua về tình trạng và vị trí (ít nhất 5 ký tự).',
      );
      return false;
    }
    return true;
  }

  Future<void> _sendSms() async {
    if (!_validateInputs()) return;
    final body = _generatedSmsBody;
    final encodedBody = Uri.encodeComponent(body);
    final recipient = _gatewayPhone.replaceAll(RegExp(r'[^+\d]'), '');
    final uri = Uri.parse(
      recipient.isNotEmpty
          ? 'sms:$recipient?body=$encodedBody'
          : 'sms:?body=$encodedBody',
    );
    try {
      var launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        launched = await launchUrl(uri);
      }
      if (!launched && mounted) {
        await Clipboard.setData(ClipboardData(text: body));
        if (!mounted) return;
        showFailure(
          context,
          'Thiết bị không mở được ứng dụng SMS trực tiếp. Đã sao chép nội dung tin nhắn để bạn tự gửi.',
        );
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: body));
      if (mounted) {
        showFailure(
          context,
          'Không mở được ứng dụng SMS. Đã sao chép nội dung tin nhắn để bạn tự gửi.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Gửi yêu cầu qua SMS',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_requirePin && !_hasSmsPin) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningContainer,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.warningBorder),
                  ),
                  child: Text(
                    'Lưu ý: Tài khoản của bạn chưa cài mã PIN SMS theo cấu hình hiện tại của hệ thống.',
                    style: AppTypography.secondary.copyWith(
                      color: AppColors.warning,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],

              if (_requirePin) ...[
                Text('Mã PIN SMS (4–6 chữ số)', style: AppTypography.sectionTitle),
                const SizedBox(height: 8),
                TextField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  obscureText: true,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Nhập PIN SMS cá nhân',
                    counterText: '',
                    filled: true,
                    fillColor: AppColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              Text('Mức độ khẩn cấp', style: AppTypography.sectionTitle),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Khẩn cấp (KC)'),
                    selected: _urgencyCode == 'KC',
                    onSelected: (_) => setState(() => _urgencyCode = 'KC'),
                  ),
                  ChoiceChip(
                    label: const Text('Cao (CA)'),
                    selected: _urgencyCode == 'CA',
                    onSelected: (_) => setState(() => _urgencyCode = 'CA'),
                  ),
                  ChoiceChip(
                    label: const Text('Trung bình (TB)'),
                    selected: _urgencyCode == 'TB',
                    onSelected: (_) => setState(() => _urgencyCode = 'TB'),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              Text('Số người cần hỗ trợ', style: AppTypography.sectionTitle),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.remove_circle_outline,
                      size: 32,
                    ),
                    color: AppColors.primary,
                    onPressed: _peopleCount > 1
                        ? () => setState(() => _peopleCount--)
                        : null,
                  ),
                  Text('$_peopleCount người', style: AppTypography.cardTitle),
                  IconButton(
                    icon: const Icon(
                      Icons.add_circle_outline,
                      size: 32,
                    ),
                    color: AppColors.primary,
                    onPressed: _peopleCount < 50
                        ? () => setState(() => _peopleCount++)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              Text('Nhu cầu hỗ trợ', style: AppTypography.sectionTitle),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _needOptions.entries)
                    FilterChip(
                      label: Text('${entry.value} (${entry.key})'),
                      selected: _selectedNeeds.contains(entry.key),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedNeeds.add(entry.key);
                          } else {
                            _selectedNeeds.remove(entry.key);
                          }
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),

              Text(
                'Mô tả sơ qua về tình trạng',
                style: AppTypography.sectionTitle,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _situationController,
                style: AppTypography.body,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText:
                      'Ví dụ: Thôn Nam Hải, nước ngập sâu tới ngực, nhà 2 tầng mái xanh',
                  filled: true,
                  fillColor: AppColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Preview SMS Card
              Text('Xem trước nội dung SMS', style: AppTypography.sectionTitle),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.primary),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            _gatewayPhone.isNotEmpty
                                ? 'Số nhận SMS hỗ trợ: $_gatewayPhone'
                                : 'Số nhận SMS hỗ trợ: Chưa cấu hình số tổng đài',
                            style: AppTypography.bodyMedium.copyWith(
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ),
                        const Icon(Icons.sms, color: AppColors.primaryDark),
                      ],
                    ),
                    const Divider(height: 16, color: AppColors.border),
                    SelectableText(
                      _generatedSmsBody,
                      style: AppTypography.bodyMedium.copyWith(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              AppButton(
                text: 'Mở ứng dụng SMS để gửi',
                icon: Icons.send,
                onPressed: _sendSms,
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
