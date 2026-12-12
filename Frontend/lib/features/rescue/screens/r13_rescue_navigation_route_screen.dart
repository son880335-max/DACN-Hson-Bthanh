import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/permission_helper.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/widgets/vietnam_map_widget.dart';
import '../widgets/hazard_report_sheet.dart';

/// Màn hình dẫn đường riêng cho từng yêu cầu cứu trợ đã tiếp nhận.
class R13RescueNavigationRouteScreen extends StatefulWidget {
  final String taskId;
  final String address;
  final double? targetLat;
  final double? targetLon;
  final String? province;
  final String? offlinePmtilesPath;
  final List<Map<String, dynamic>> tasks;

  const R13RescueNavigationRouteScreen({
    super.key,
    this.taskId = '',
    this.address = '',
    this.targetLat,
    this.targetLon,
    this.province,
    this.offlinePmtilesPath,
    this.tasks = const [],
  });

  @override
  State<R13RescueNavigationRouteScreen> createState() =>
      _R13RescueNavigationRouteScreenState();
}

class _R13RescueNavigationRouteScreenState
    extends State<R13RescueNavigationRouteScreen> {
  double? _originLat;
  double? _originLon;
  double? _destLat;
  double? _destLon;
  String _address = '';
  List<MapHazardPoint> _hazards = [];
  bool _loading = true;
  bool _locatingOrigin = false;
  String? _originStatus;

  @override
  void initState() {
    super.initState();
    _destLat = widget.targetLat;
    _destLon = widget.targetLon;
    _address = widget.address;
    if (_address.isEmpty && widget.tasks.isNotEmpty) {
      _address = (widget.tasks.first['address'] ?? '').toString();
    }
    _load();
  }

  List<MapHazardPoint> _toHazardPoints(List<Map<String, dynamic>> raw) {
    return raw
        .where((h) => h['latitude'] != null && h['longitude'] != null)
        .map(
          (h) => MapHazardPoint(
            id: (h['id'] ?? '').toString(),
            latitude: (h['latitude'] as num).toDouble(),
            longitude: (h['longitude'] as num).toDouble(),
            severity: (h['severity'] ?? 'danger').toString(),
            kind: (h['kind'] ?? 'flood_zone').toString(),
            title: (h['title'] ?? '').toString(),
            radiusMetres: (h['radiusMetres'] as num?)?.toInt() ?? 500,
          ),
        )
        .toList();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      if ((_destLat == null || _destLon == null) && widget.taskId.isNotEmpty) {
        final detail = await reliefRepository.dispatchDetail(widget.taskId);
        final loc = detail['location'] as Map?;
        _destLat = (loc?['latitude'] as num?)?.toDouble();
        _destLon = (loc?['longitude'] as num?)?.toDouble();
        _address = (detail['data']?['address'] ?? _address).toString();
      }
      final overview = await reliefRepository.mapOverview(
        province: widget.province,
      );
      final rawHazards = (overview['hazards'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final localPending = reliefRepository
          .hazardsForProvince(widget.province)
          .where((h) => h['localOnly'] == true)
          .toList();
      _hazards = _toHazardPoints([...localPending, ...rawHazards]);
    } catch (_) {
      if ((_destLat == null || _destLon == null) && widget.taskId.isNotEmpty) {
        final cached = await reliefRepository.cachedRescueTask(widget.taskId);
        final loc = cached?['location'] as Map?;
        _destLat = (loc?['latitude'] as num?)?.toDouble();
        _destLon = (loc?['longitude'] as num?)?.toDouble();
        if (_address.isEmpty) {
          _address =
              (cached?['data']?['address'] ?? cached?['region'] ?? '').toString();
        }
      }
      _hazards = _toHazardPoints(
        reliefRepository.hazardsForProvince(widget.province),
      );
    }

    if (mounted) setState(() => _loading = false);
    if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_fetchOriginGps());
    }
  }

  Future<void> _fetchOriginGps({bool interactive = false}) async {
    if (_locatingOrigin) return;
    if (mounted) setState(() => _locatingOrigin = true);
    try {
      final outcome = await PermissionHelper.ensureLocationPermission(
        context,
        rationale:
            'Ứng dụng cần vị trí GPS để hiển thị vị trí xuất phát của đội trên bản đồ.',
        interactive: interactive,
      );
      if (outcome != PermissionOutcome.granted) {
        if (!mounted) return;
        setState(() {
          _originStatus = outcome == PermissionOutcome.serviceDisabled
              ? 'Định vị GPS đang tắt.'
              : 'Chưa cấp quyền vị trí.';
        });
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (!mounted) return;
      setState(() {
        _originLat = pos.latitude;
        _originLon = pos.longitude;
        _originStatus =
            'Vị trí đội: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _originStatus = 'Chưa lấy được tín hiệu GPS.');
    } finally {
      if (mounted) setState(() => _locatingOrigin = false);
    }
  }

  Future<void> _openGoogleMapsDirect() async {
    if (_destLat == null || _destLon == null) {
      showFailure(context, 'Chưa có tọa độ điểm đến.');
      return;
    }
    final url = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=$_destLat,$_destLon&travelmode=driving',
    );
    try {
      var opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!opened) {
        opened = await launchUrl(url, mode: LaunchMode.platformDefault);
      }
      if (!opened && mounted) {
        await Clipboard.setData(ClipboardData(text: '$_destLat,$_destLon'));
        if (!mounted) return;
        showFailure(
          context,
          'Không mở được Google Maps. Đã sao chép tọa độ $_destLat, $_destLon.',
        );
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: '$_destLat,$_destLon'));
      if (mounted) {
        showFailure(
          context,
          'Không mở được Google Maps. Đã sao chép tọa độ $_destLat, $_destLon.',
        );
      }
    }
  }

  Future<void> _reportHazard() async {
    final reported = await showHazardReportSheet(
      context,
      initialProvince: widget.province,
      initialLat: _originLat,
      initialLon: _originLon,
    );
    if (reported && mounted) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final markers = <MapMarkerPoint>[
      if (_originLat != null && _originLon != null)
        MapMarkerPoint(
          id: 'origin',
          latitude: _originLat!,
          longitude: _originLon!,
          label: 'Vị trí đội',
          colorHex: '#0284C7',
          radius: 9,
        ),
      if (_destLat != null && _destLon != null)
        MapMarkerPoint(
          id: 'dest',
          latitude: _destLat!,
          longitude: _destLon!,
          label: 'Điểm đến',
          colorHex: '#DC2626',
          radius: 10,
        ),
    ];

    final route = <List<double>>[
      if (_originLat != null &&
          _originLon != null &&
          _destLat != null &&
          _destLon != null) ...[
        [_originLat!, _originLon!],
        [_destLat!, _destLon!],
      ],
    ];

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Dẫn đường cứu trợ',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.borderSubtle)),
          ),
          child: Row(
            children: [
              Expanded(
                child: AppButton(
                  text: 'Báo nguy hiểm',
                  icon: Icons.warning_amber_rounded,
                  variant: AppButtonVariant.outlined,
                  onPressed: _reportHazard,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: AppButton(
                  text: 'Mở Google Maps',
                  icon: Icons.directions,
                  onPressed: _openGoogleMapsDirect,
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    VietnamMapWidget(
                      height: 310,
                      centerLat: _destLat ?? _originLat ?? 16.0,
                      centerLon: _destLon ?? _originLon ?? 107.5,
                      zoom: _destLat != null ? 13.5 : 5.5,
                      showHazardLegend: true,
                      offlinePmtilesPath: widget.offlinePmtilesPath,
                      markers: markers,
                      hazards: _hazards,
                      routePoints: route,
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Điểm đến cứu trợ', style: AppTypography.cardTitle),
                          const SizedBox(height: 6),
                          if (_address.isNotEmpty)
                            Text(_address, style: AppTypography.body),
                          Text(
                            _destLat != null && _destLon != null
                                ? 'Tọa độ: ${_destLat!.toStringAsFixed(5)}, ${_destLon!.toStringAsFixed(5)}'
                                : 'Chưa có tọa độ điểm đến.',
                            style: AppTypography.secondary,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Điểm nguy hiểm trong khu vực: ${_hazards.length}',
                            style: AppTypography.secondary,
                          ),
                          if (_originStatus != null) ...[
                            const SizedBox(height: 4),
                            Text(_originStatus!, style: AppTypography.secondary),
                          ],
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _locatingOrigin
                                  ? null
                                  : () => _fetchOriginGps(interactive: true),
                              icon: const Icon(Icons.my_location, size: 18),
                              label: Text(
                                _locatingOrigin
                                    ? 'Đang lấy vị trí...'
                                    : 'Cập nhật vị trí đội',
                              ),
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
        ),
      ),
    );
  }
}
