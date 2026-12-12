import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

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
import '../../../core/widgets/permission_helper.dart';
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
    'Cứu hộ',
    'Sơ tán',
    'Thuốc men',
    'Nước uống',
    'Thực phẩm',
  ];

  static const List<String> _situationPresets = [
    'Nước dâng nhanh, mắc kẹt',
    'Có người già / trẻ nhỏ',
    'Cần cấp cứu y tế',
    'Nhà sập / sạt lở',
  ];

  final Set<String> _selectedNeeds = {'Cứu hộ', 'Sơ tán'};
  final Set<String> _selectedSituations = {};
  final _addressController = TextEditingController();
  final _noteController = TextEditingController();
  final _picker = ImagePicker();

  int _people = 1;
  double? _latitude;
  double? _longitude;
  String _locationSource = 'gps';
  String? _locationConfirmedAt;
  String? _pickedAddress;
  String _gpsMessage = 'Đang xác định vị trí của bạn...';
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
          '${_locationSource == 'gps' ? 'Vị trí GPS' : 'Đã ghim'}: ${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}';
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
    _addressController.dispose();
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

  Future<void> _locateGps({bool silentError = false}) async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _gpsMessage = 'Đang lấy tọa độ GPS...';
    });
    try {
      final outcome = await PermissionHelper.ensureLocationPermission(
        context,
        rationale:
            'Ứng dụng cần vị trí GPS để gửi chính xác tọa độ cầu cứu khẩn cấp cho đội cứu hộ.',
        interactive: !silentError,
      );
      if (outcome != PermissionOutcome.granted) {
        if (!mounted) return;
        setState(() {
          if (_latitude == null || _longitude == null) {
            _gpsMessage = outcome == PermissionOutcome.serviceDisabled
                ? 'Định vị đang tắt. Hãy bật GPS hoặc chọn vị trí trên bản đồ.'
                : 'Chưa có quyền vị trí. Hãy chọn vị trí trên bản đồ hoặc thử lại.';
          }
        });
        if (!silentError && outcome == PermissionOutcome.denied) {
          showFailure(
            context,
            'Chưa có quyền vị trí. Bạn có thể chọn vị trí trên bản đồ hoặc thử lại.',
          );
        }
        return;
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
          _gpsMessage = 'Chưa có GPS. Hãy chọn vị trí trên bản đồ hoặc thử lại.';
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
        if (_addressController.text.trim().isEmpty) {
          _addressController.text = _pickedAddress!;
        }
        _gpsMessage = picked.label!.trim();
      } else {
        _gpsMessage =
            'Đã ghim vị trí: ${picked.latitude.toStringAsFixed(5)}, ${picked.longitude.toStringAsFixed(5)}';
      }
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
      return 'Cần cứu hộ khẩn cấp.';
    }
    return parts.join('. ');
  }

  Future<void> _captureQuickPhoto() async {
    if (_capturingPhoto) return;
    if (!await ensureCitizenSignedIn(
      context,
      reason: 'Đăng nhập để đính kèm ảnh hiện trường.',
    )) {
      return;
    }
    if (!mounted) return;
    final cameraOutcome = await PermissionHelper.ensureCameraPermission(
      context,
      rationale:
          'Ứng dụng cần quyền máy ảnh để chụp ảnh hiện trường gửi kèm yêu cầu cứu hộ khẩn cấp.',
    );
    if (!mounted) return;
    if (cameraOutcome != PermissionOutcome.granted) {
      if (cameraOutcome == PermissionOutcome.denied) {
        showFailure(
          context,
          'Chưa cấp quyền máy ảnh. Bạn vẫn có thể gửi báo cáo khẩn cấp không cần ảnh.',
        );
      }
      return;
    }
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
        showFailure(context, 'Ảnh quá lớn. Bạn vẫn có thể gửi ngay không cần ảnh.');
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
        showFailure(context, 'Chưa chụp được ảnh. Bạn vẫn có thể gửi báo cáo ngay.');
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
      reason: 'Đăng nhập để gửi báo cáo khẩn cấp kèm số điện thoại liên hệ.',
    )) {
      return;
    }
    if (!mounted) return;

    final manualAddress = _addressController.text.trim();
    if (_latitude == null || _longitude == null) {
      showFailure(
        context,
        'Hãy bấm "Định vị vị trí hiện tại" hoặc chọn "Ghim vị trí trên bản đồ" để đội cứu hộ biết tọa độ của bạn.',
      );
      return;
    }
    if (_selectedNeeds.isEmpty) {
      showFailure(context, 'Chọn ít nhất 1 hỗ trợ cần thiết.');
      return;
    }

    final fallbackGpsAddress =
        'Vị trí GPS (${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)})';
    final resolvedAddress = manualAddress.isNotEmpty
        ? manualAddress
        : (_pickedAddress != null && _pickedAddress!.trim().isNotEmpty)
        ? _pickedAddress!.trim()
        : fallbackGpsAddress;
    final landmark = manualAddress;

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
          'Đã lưu báo cáo trên máy và sẽ tự gửi ngay khi có sóng.',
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
                  'Đã gửi báo cáo khẩn cấp',
                  style: AppTypography.cardTitle,
                ),
              ),
            ],
          ),
          content: Text(
            'Mã yêu cầu: ${result['requestId']}\n'
            'Hệ thống đã chuyển ngay tới các đội cứu hộ quanh khu vực.\n'
            'Thời gian: ${formatTimestamp(result['serverSavedAt']?.toString(), seconds: true)}',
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
                  // 1. Vị trí cứu nạn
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
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text('Vị trí hiện tại', style: AppTypography.cardTitle),
                            ),
                            if (_locating)
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _gpsMessage,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.secondaryMedium.copyWith(
                            color: hasLocation ? AppColors.primaryDark : AppColors.warning,
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.tonalIcon(
                          onPressed: _locating
                              ? null
                              : () => _locateGps(silentError: false),
                          icon: const Icon(Icons.my_location, size: 18),
                          label: Text(
                            _locating
                                ? 'Đang định vị...'
                                : 'Định vị vị trí hiện tại',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryContainer,
                            foregroundColor: AppColors.primaryDark,
                            minimumSize: const Size.fromHeight(44),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _addressController,
                          maxLength: 300,
                          decoration: const InputDecoration(
                            labelText: 'Địa chỉ / điểm dễ nhận biết',
                            hintText: 'VD: Thôn 3, nhà mái tôn xanh gần cầu...',
                            counterText: '',
                            isDense: true,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: _pinOnMap,
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: AppColors.primary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                            ),
                            icon: const Icon(Icons.pin_drop_outlined, size: 16),
                            label: const Text('Hoặc ghim vị trí trên bản đồ'),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // 2. Số người, tình huống & hỗ trợ cần thiết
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
                        Row(
                          children: [
                            Expanded(
                              child: Text('Số người cần cứu', style: AppTypography.cardTitle),
                            ),
                            IconButton.filledTonal(
                              tooltip: 'Giảm số người',
                              onPressed: _people > 1 ? () => setState(() => _people--) : null,
                              icon: const Icon(Icons.remove),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(
                                '$_people',
                                style: AppTypography.cardTitle.copyWith(
                                  color: const Color(0xFFDC2626),
                                  fontSize: 18,
                                ),
                              ),
                            ),
                            IconButton.filledTonal(
                              tooltip: 'Tăng số người',
                              onPressed: _people < 5000 ? () => setState(() => _people++) : null,
                              icon: const Icon(Icons.add),
                            ),
                          ],
                        ),
                        const Divider(height: 18, color: AppColors.borderSubtle),
                        Text('Cần hỗ trợ', style: AppTypography.bodyMedium),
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
                        const Divider(height: 18, color: AppColors.borderSubtle),
                        Text('Tình trạng hiện tại', style: AppTypography.bodyMedium),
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
                            labelText: 'Ghi chú thêm',
                            hintText: 'VD: Nước dâng tới ngực, pin sắp hết...',
                            counterText: '',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _capturingPhoto ? null : _captureQuickPhoto,
                                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                                label: Text(
                                  _scenePhoto == null ? 'Chụp ảnh hiện trường' : 'Chụp lại ảnh',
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
                                  child: LocalEvidencePreview(photo: _scenePhoto!),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Bỏ ảnh',
                                onPressed: _removeScenePhoto,
                                icon: const Icon(Icons.close, color: AppColors.danger),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),
                  const SyncStatus(),

                  AppButton(
                    text: 'GỬI BÁO CÁO KHẨN CẤP (SOS)',
                    icon: Icons.sos,
                    type: AppButtonType.dangerSolid,
                    minHeight: 58,
                    isLoading: _submitting,
                    onPressed: _submitSos,
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
