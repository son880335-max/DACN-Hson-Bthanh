import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/permission_helper.dart';
import '../../../core/widgets/sync_status.dart';

/// Báo cáo khu vực nguy hiểm: chỉ cần tọa độ GPS hiện tại và ảnh chụp hiện trường.
Future<bool> showHazardReportSheet(
  BuildContext context, {
  String? initialProvince,
  double? initialLat,
  double? initialLon,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _HazardReportSheet(
      initialProvince: initialProvince,
      initialLat: initialLat,
      initialLon: initialLon,
    ),
  );
  return result == true;
}

class _HazardReportSheet extends StatefulWidget {
  const _HazardReportSheet({
    this.initialProvince,
    this.initialLat,
    this.initialLon,
  });

  final String? initialProvince;
  final double? initialLat;
  final double? initialLon;

  @override
  State<_HazardReportSheet> createState() => _HazardReportSheetState();
}

class _HazardReportSheetState extends State<_HazardReportSheet> {
  final _picker = ImagePicker();
  final List<Uint8List> _photos = [];

  double? _lat;
  double? _lon;
  double? _accuracy;
  bool _locating = false;
  bool _submitting = false;
  String? _gpsError;

  @override
  void initState() {
    super.initState();
    _lat = widget.initialLat;
    _lon = widget.initialLon;
    if (_lat == null || _lon == null) {
      if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _fetchGps(interactive: false);
        });
      }
    }
  }

  Future<void> _fetchGps({bool interactive = true}) async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _gpsError = null;
    });
    try {
      final outcome = await PermissionHelper.ensureLocationPermission(
        context,
        rationale:
            'Ứng dụng cần tọa độ GPS hiện tại để đánh dấu vị trí khu vực nguy hiểm.',
        interactive: interactive,
      );
      if (outcome != PermissionOutcome.granted) {
        if (!mounted) return;
        setState(() {
          _gpsError = outcome == PermissionOutcome.serviceDisabled
              ? 'Định vị GPS đang tắt.'
              : 'Chưa cấp quyền vị trí.';
        });
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      setState(() {
        _lat = pos.latitude;
        _lon = pos.longitude;
        _accuracy = pos.accuracy;
        _gpsError = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _gpsError = 'Chưa lấy được tọa độ GPS.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _capturePhoto(ImageSource source) async {
    if (_photos.length >= 3 || _submitting) return;
    if (source == ImageSource.camera) {
      final camOutcome = await PermissionHelper.ensureCameraPermission(
        context,
        rationale: 'Ứng dụng cần quyền máy ảnh để chụp ảnh khu vực nguy hiểm.',
      );
      if (!mounted || camOutcome != PermissionOutcome.granted) return;
    }
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 80,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() => _photos.add(bytes));
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (e.code.toLowerCase().contains('denied') ||
          e.code.toLowerCase().contains('permission')) {
        await PermissionHelper.showOpenSettingsDialog(
          context,
          title: 'Cần quyền truy cập ảnh',
          message: 'Hãy mở Cài đặt để cấp quyền máy ảnh hoặc thư viện ảnh.',
        );
      } else {
        showFailure(context, 'Không mở được máy ảnh.');
      }
    } catch (_) {
      if (mounted) showFailure(context, 'Không chụp được ảnh.');
    }
  }

  Future<void> _submit() async {
    if (_lat == null || _lon == null || _photos.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    try {
      final res = await reliefRepository.submitHazardReport(
        latitude: _lat!,
        longitude: _lon!,
        photoBytes: List<Uint8List>.from(_photos),
        province: widget.initialProvince,
      );
      if (!mounted) return;
      final queued = res['queued'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            queued
                ? 'Đã lưu báo cáo khu vực nguy hiểm (chờ đồng bộ).'
                : 'Đã gửi báo cáo khu vực nguy hiểm.',
          ),
          backgroundColor: AppColors.primary,
        ),
      );
      Navigator.of(context).pop(true);
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (_) {
      if (mounted) showFailure(context, 'Chưa gửi được báo cáo.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasGps = _lat != null && _lon != null;
    final canSubmit = hasGps && _photos.isNotEmpty && !_submitting;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Text('Báo cáo khu vực nguy hiểm', style: AppTypography.sectionTitle),
            const SizedBox(height: 12),

            // 1. Tọa độ GPS hiện tại (bắt buộc)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.my_location,
                    color: hasGps ? AppColors.success : AppColors.danger,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Vị trí hiện tại (GPS)', style: AppTypography.bodyMedium),
                        const SizedBox(height: 2),
                        Text(
                          _locating
                              ? 'Đang định vị GPS...'
                              : hasGps
                              ? '${_lat!.toStringAsFixed(5)}, ${_lon!.toStringAsFixed(5)}${_accuracy != null ? ' (±${_accuracy!.round()}m)' : ''}'
                              : (_gpsError ?? 'Chưa có tọa độ GPS'),
                          style: AppTypography.secondary.copyWith(
                            color: hasGps ? AppColors.success : AppColors.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: _locating ? null : () => _fetchGps(interactive: true),
                    child: const Text('Lấy GPS'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. Ảnh chụp hiện trường (bắt buộc)
            Text(
              'Ảnh chụp hiện trường (${_photos.length}/3)',
              style: AppTypography.bodyMedium,
            ),
            if (_photos.length < 3) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _submitting
                          ? null
                          : () => _capturePhoto(ImageSource.camera),
                      icon: const Icon(Icons.photo_camera_outlined, size: 18),
                      label: const Text('Chụp ảnh'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _submitting
                          ? null
                          : () => _capturePhoto(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('Chọn ảnh'),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            if (_photos.isEmpty)
              Text(
                'Bắt buộc có ít nhất 1 ảnh chụp hiện trường.',
                style: AppTypography.secondary.copyWith(color: AppColors.danger),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < _photos.length; i++)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            _photos[i],
                            width: 76,
                            height: 76,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: InkWell(
                            onTap: _submitting
                                ? null
                                : () => setState(() => _photos.removeAt(i)),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: const BoxDecoration(
                                color: Colors.black87,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.close,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Hủy'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.danger,
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: canSubmit ? _submit : null,
                    child: _submitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Gửi báo cáo'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
