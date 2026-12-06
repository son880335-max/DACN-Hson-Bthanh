import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_draft.dart';
import '../../../core/data/request_presentation.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/auth_guard.dart';
import '../../../core/widgets/evidence_preview.dart';
import '../../../core/widgets/location_picker.dart';
import '../../../core/widgets/sync_status.dart';
import 'c08_request_detail_waiting_screen.dart';

class C02EmergencySosScreen extends StatefulWidget {
  final double? initialLatitude;
  final double? initialLongitude;
  final String? initialLocationSource;

  const C02EmergencySosScreen({
    super.key,
    this.initialLatitude,
    this.initialLongitude,
    this.initialLocationSource,
  });

  @override
  State<C02EmergencySosScreen> createState() => _C02EmergencySosScreenState();
}

class _C02EmergencySosScreenState extends State<C02EmergencySosScreen> {
  static const List<String> _sosNeedOrder = [
    'Sơ tán',
    'Cứu hộ',
    'Thuốc men',
    'Nước uống',
    'Thực phẩm',
  ];

  static const List<String> _situationPresets = [
    'Nước dâng nhanh, mắc kẹt',
    'Có người già / trẻ em bị cô lập',
    'Cần cấp cứu y tế',
    'Nhà sập / sạt lở',
  ];

  final Set<String> _selectedNeeds = {'Cứu hộ', 'Sơ tán'};
  final Set<String> _selectedSituations = {};
  final _landmarkController = TextEditingController();
  final _noteController = TextEditingController();
  final _picker = ImagePicker();

  int _people = 1;
  double? _latitude;
  double? _longitude;
  String _locationSource = 'gps';
  String? _locationConfirmedAt;
  String? _pickedAddress;
  String _gpsMessage = 'Đang tự động lấy vị trí GPS...';
  bool _locating = false;
  bool _capturingPhoto = false;
  bool _submitting = false;
  Json? _scenePhoto;

  @override
  void initState() {
    super.initState();
    _syncDefaultNeeds();
    if (widget.initialLatitude != null && widget.initialLongitude != null) {
      _latitude = widget.initialLatitude;
      _longitude = widget.initialLongitude;
      _locationSource = widget.initialLocationSource ?? 'gps';
      _locationConfirmedAt = DateTime.now().toUtc().toIso8601String();
      _gpsMessage =
          'Đã xác định vị trí (${_locationSource == 'gps' ? 'GPS' : 'Đã ghim'}): ${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}';
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _locateGps(silentError: true);
      });
    }
  }

  void _syncDefaultNeeds() {
    final available = reliefRepository.reliefTypes;
    if (available.isEmpty) return;
    _selectedNeeds.removeWhere((t) => !available.contains(t));
    if (_selectedNeeds.isEmpty) {
      for (final preferred in ['Cứu hộ', 'Sơ tán']) {
        if (available.contains(preferred)) _selectedNeeds.add(preferred);
      }
      if (_selectedNeeds.isEmpty) {
        _selectedNeeds.add(available.first);
      }
    }
  }

  @override
  void dispose() {
    _landmarkController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  List<String> get _availableNeedOptions {
    final catalog = reliefRepository.reliefTypes;
    final ordered = <String>[
      for (final item in _sosNeedOrder)
        if (catalog.contains(item)) item,
      for (final item in catalog)
        if (!_sosNeedOrder.contains(item)) item,
    ];
    return ordered.isEmpty ? _sosNeedOrder : ordered;
  }

  String get _resolvedUrgency {
    final levels = reliefRepository.urgencyLevels;
    if (levels.contains('Khẩn cấp')) return 'Khẩn cấp';
    return levels.isNotEmpty ? levels.first : 'Khẩn cấp';
  }

  Future<void> _callEmergencyNumber(String number) async {
    final uri = Uri.parse('tel:$number');
    try {
      final launched = await launchUrl(uri);
      if (!launched) {
        await Clipboard.setData(ClipboardData(text: number));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Thiết bị không gọi trực tiếp được. Đã sao chép số khẩn cấp $number.',
              ),
              backgroundColor: AppColors.danger,
            ),
          );
        }
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: number));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã sao chép số khẩn cấp $number.'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _locateGps({bool silentError = false}) async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _gpsMessage = 'Đang lấy tọa độ GPS hiện tại...';
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw 'Định vị đang tắt. Hãy bật GPS hoặc bấm "Ghim trên bản đồ".';
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw 'Chưa cấp quyền vị trí. Hãy bấm "Ghim trên bản đồ".';
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      setState(() {
        _latitude = pos.latitude;
        _longitude = pos.longitude;
        _locationSource = 'gps';
        _locationConfirmedAt = DateTime.now().toUtc().toIso8601String();
        _gpsMessage =
            'Đã lấy GPS: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_latitude == null || _longitude == null) {
          _gpsMessage =
              'Chưa lấy được GPS tự động. Hãy bấm "Ghim trên bản đồ" hoặc "Lấy lại GPS".';
        }
      });
      if (!silentError) {
        showFailure(context, e);
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _pinOnMap() async {
    final picked = await showDialog<PickedLocation>(
      context: context,
      builder: (_) => LocationPicker(
        latitude: _latitude,
        longitude: _longitude,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _latitude = picked.latitude;
      _longitude = picked.longitude;
      _locationSource = 'pin';
      _locationConfirmedAt = DateTime.now().toUtc().toIso8601String();
      if (picked.label != null && picked.label!.trim().isNotEmpty) {
        _pickedAddress = picked.label!.trim();
      }
      _gpsMessage =
          'Đã ghim vị trí: ${picked.latitude.toStringAsFixed(5)}, ${picked.longitude.toStringAsFixed(5)}';
    });
  }

  void _toggleSituation(String preset) {
    setState(() {
      if (_selectedSituations.contains(preset)) {
        _selectedSituations.remove(preset);
      } else {
        _selectedSituations.add(preset);
      }
    });
  }

  String _composeDescription() {
    final parts = <String>[
      ..._selectedSituations,
      if (_noteController.text.trim().isNotEmpty) _noteController.text.trim(),
    ];
    if (parts.isEmpty) {
      return 'Báo cáo khẩn cấp SOS cần cứu hộ ngay.';
    }
    return parts.join('. ');
  }

  Future<void> _captureQuickPhoto() async {
    if (_capturingPhoto) return;
    if (!await ensureCitizenSignedIn(
      context,
      reason: 'Đăng nhập để đính kèm ảnh hiện trường vào báo cáo SOS.',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _capturingPhoto = true);
    try {
      final file = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 75,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 8 * 1024 * 1024) {
        showFailure(
          context,
          'Ảnh quá lớn. Bạn vẫn có thể gửi SOS ngay mà không cần ảnh.',
        );
        return;
      }
      final saved = await reliefRepository.savePhoto(
        bytes,
        latitude: _latitude,
        longitude: _longitude,
        capturedAt: DateTime.now().toUtc(),
      );
      if (!mounted) return;
      if (_scenePhoto != null) {
        await reliefRepository.removePhoto(_scenePhoto!);
      }
      setState(() => _scenePhoto = saved);
    } catch (_) {
      if (mounted) {
        showFailure(
          context,
          'Không chụp được ảnh lúc này. Bạn có thể gửi báo cáo SOS ngay mà không cần ảnh.',
        );
      }
    } finally {
      if (mounted) setState(() => _capturingPhoto = false);
    }
  }

  Future<void> _removeScenePhoto() async {
    final old = _scenePhoto;
    if (old == null) return;
    setState(() => _scenePhoto = null);
    try {
      await reliefRepository.removePhoto(old);
    } catch (_) {}
  }

  Future<void> _submitSos() async {
    if (_submitting) return;
    if (!await ensureCitizenSignedIn(
      context,
      reason: 'Đăng nhập để gửi Báo cáo khẩn cấp (SOS) kèm số điện thoại liên lạc.',
    )) {
      return;
    }
    if (!mounted) return;

    if (_latitude == null || _longitude == null) {
      showFailure(
        context,
        'Chưa có vị trí cần cứu nạn. Hãy bấm "Ghim trên bản đồ" hoặc "Lấy lại GPS".',
      );
      return;
    }
    if (_selectedNeeds.isEmpty) {
      showFailure(context, 'Chọn ít nhất 1 nhu cầu khẩn cấp.');
      return;
    }

    final landmark = _landmarkController.text.trim();
    final fallbackGpsAddress =
        'Vị trí GPS (${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)})';
    final resolvedAddress =
        (_pickedAddress != null && _pickedAddress!.trim().isNotEmpty)
        ? _pickedAddress!.trim()
        : fallbackGpsAddress;

    final draft = RequestDraft(
      values: {
        ...RequestDraft().values,
        'types': _selectedNeeds.toList(),
        'people': _people,
        'elderly': 0,
        'children': 0,
        'disabled': 0,
        'special': 0,
        'specialNotes': '',
        'description': _composeDescription(),
        'urgency': _resolvedUrgency,
        'address': resolvedAddress,
        'landmark': landmark,
        'latitude': _latitude,
        'longitude': _longitude,
        'locationSource': _locationSource,
        'locationConfirmedAt':
            _locationConfirmedAt ?? DateTime.now().toUtc().toIso8601String(),
        'isEmergency': true,
        'legalBasis': 'vital_interest',
        'evidenceIds': <String>[],
      },
      photos: _scenePhoto != null ? [_scenePhoto!] : <Json>[],
    );

    setState(() => _submitting = true);
    try {
      final result = await reliefRepository.submit(draft);
      if (!mounted) return;
      if (result['pending'] == true) {
        showFailure(
          context,
          'Báo cáo SOS đã lưu trên máy và sẽ tự gửi ngay khi có sóng. Nếu nguy cấp, hãy gọi ngay 112 / 114!',
        );
        return;
      }
      if (mounted) setState(() => _submitting = false);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.sos, color: Color(0xFFDC2626)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã gửi SOS khẩn cấp',
                  style: AppTypography.cardTitle,
                ),
              ),
            ],
          ),
          content: Text(
            'Mã yêu cầu: ${result['requestId']}\n'
            'Hệ thống đã xếp ưu tiên khẩn cấp lên đầu hàng đợi cứu hộ.\n'
            'Ghi nhận lúc: ${formatTimestamp(result['serverSavedAt']?.toString(), seconds: true)}',
          ),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Theo dõi cứu hộ'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => C08RequestDetailWaitingScreen(
            requestId: result['requestId'].toString(),
          ),
        ),
        (route) => route.isFirst,
      );
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasLocation = _latitude != null && _longitude != null;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Báo cáo khẩn cấp (SOS)',
        showBackButton: true,
        onBack: () {
          if (!_submitting) Navigator.of(context).pop();
        },
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Direct Emergency Hotline Call Banner (112 / 114)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFDC2626),
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.phone_in_talk,
                              color: Color(0xFFDC2626),
                              size: 24,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Gọi khẩn cấp trực tiếp (không cần mạng)',
                                style: AppTypography.cardTitle.copyWith(
                                  color: const Color(0xFF991B1B),
                                  fontSize: 16,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFDC2626),
                                foregroundColor: Colors.white,
                                minimumSize: const Size(140, 48),
                              ),
                              onPressed: () => _callEmergencyNumber('112'),
                              icon: const Icon(Icons.call, size: 18),
                              label: const Text('Gọi 112 (Cứu nạn)'),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                side: const BorderSide(
                                  color: Color(0xFFDC2626),
                                  width: 1.5,
                                ),
                                minimumSize: const Size(140, 48),
                              ),
                              onPressed: () => _callEmergencyNumber('114'),
                              icon: const Icon(Icons.call, size: 18),
                              label: const Text('Gọi 114 (Cứu hộ)'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 2. Auto GPS & Quick Map Pin Card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: hasLocation
                            ? AppColors.primary
                            : AppColors.warningBorder,
                        width: 1.2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              hasLocation
                                  ? Icons.check_circle
                                  : Icons.gps_not_fixed,
                              color: hasLocation
                                  ? AppColors.success
                                  : AppColors.warning,
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '1. Vị trí cứu nạn',
                                style: AppTypography.cardTitle,
                              ),
                            ),
                            if (_locating)
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _gpsMessage,
                          style: AppTypography.secondaryMedium.copyWith(
                            color: hasLocation
                                ? AppColors.primaryDark
                                : AppColors.warning,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _locating
                                  ? null
                                  : () => _locateGps(silentError: false),
                              icon: const Icon(Icons.my_location, size: 18),
                              label: const Text('Lấy lại GPS'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _pinOnMap,
                              icon: const Icon(
                                Icons.pin_drop_outlined,
                                size: 18,
                              ),
                              label: const Text('Ghim trên bản đồ'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _landmarkController,
                          maxLength: 300,
                          decoration: const InputDecoration(
                            labelText:
                                'Mốc nhận diện ngắn gọn (tùy chọn khi đã có GPS)',
                            hintText: 'VD: Mái tôn xanh, tầng 2, gần cầu...',
                            counterText: '',
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 3. People Count & 1-Tap Needs
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Text(
                              '2. Số người cần cứu nạn',
                              style: AppTypography.cardTitle,
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton.filledTonal(
                                  tooltip: 'Giảm số người',
                                  onPressed: _people > 1
                                      ? () => setState(() => _people--)
                                      : null,
                                  icon: const Icon(Icons.remove),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    '$_people người',
                                    style: AppTypography.cardTitle.copyWith(
                                      color: const Color(0xFFDC2626),
                                      fontSize: 18,
                                    ),
                                  ),
                                ),
                                IconButton.filledTonal(
                                  tooltip: 'Tăng số người',
                                  onPressed: _people < 5000
                                      ? () => setState(() => _people++)
                                      : null,
                                  icon: const Icon(Icons.add),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const Divider(height: 20, color: AppColors.borderSubtle),
                        Text(
                          'Nhu cầu khẩn cấp (chạm để bật/tắt):',
                          style: AppTypography.bodyMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final need in _availableNeedOptions)
                              FilterChip(
                                label: Text(need),
                                selected: _selectedNeeds.contains(need),
                                selectedColor: const Color(0xFFFEE2E2),
                                checkmarkColor: const Color(0xFFDC2626),
                                onSelected: (selected) {
                                  setState(() {
                                    if (selected) {
                                      _selectedNeeds.add(need);
                                    } else if (_selectedNeeds.length > 1) {
                                      _selectedNeeds.remove(need);
                                    }
                                  });
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 4. 1-Tap Emergency Situation Presets + Optional Scene Photo
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '3. Tình huống hiện tại (1 chạm, không bắt buộc gõ)',
                          style: AppTypography.cardTitle,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in _situationPresets)
                              FilterChip(
                                label: Text(preset),
                                selected: _selectedSituations.contains(preset),
                                selectedColor: AppColors.warningContainer,
                                onSelected: (_) => _toggleSituation(preset),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _noteController,
                          maxLength: 500,
                          decoration: const InputDecoration(
                            labelText: 'Ghi chú nhanh thêm (tùy chọn)',
                            hintText: 'VD: Nước đã ngập tới ngực, pin yếu...',
                            counterText: '',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _capturingPhoto
                                    ? null
                                    : _captureQuickPhoto,
                                icon: const Icon(
                                  Icons.camera_alt_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _scenePhoto == null
                                      ? 'Ảnh hiện trường (tùy chọn)'
                                      : 'Chụp lại ảnh hiện trường',
                                ),
                              ),
                            ),
                            if (_scenePhoto != null) ...[
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 44,
                                height: 44,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: LocalEvidencePreview(
                                    photo: _scenePhoto!,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Bỏ ảnh',
                                onPressed: _removeScenePhoto,
                                icon: const Icon(
                                  Icons.close,
                                  color: AppColors.danger,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // 5. Transparent Legal Basis Notice (Luật BVDLCN 2025 & Điều 17 NĐ 13/2023/NĐ-CP)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.verified_user_outlined,
                          color: AppColors.primaryDark,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Theo Luật Bảo vệ dữ liệu cá nhân 2025 (Luật 91/2025/QH15) và Điều 17 Nghị định 13/2023/NĐ-CP, trường hợp khẩn cấp đe dọa tính mạng được ưu tiên xử lý cứu nạn ngay (căn cứ bảo vệ tính mạng) không cần thủ tục xác nhận rườm rà.',
                            style: AppTypography.secondary.copyWith(
                              color: AppColors.primaryDark,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),
                  const SyncStatus(),

                  // 6. Prominent Red SOS Submit Button
                  AppButton(
                    text: 'GỬI BÁO CÁO KHẨN CẤP (SOS)',
                    icon: Icons.sos,
                    type: AppButtonType.dangerSolid,
                    minHeight: 60,
                    isLoading: _submitting,
                    onPressed: _submitSos,
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
