import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/permission_helper.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/widgets/vietnam_map_widget.dart';

class R13RescueNavigationRouteScreen extends StatefulWidget {
  final String taskId;
  final String address;
  final double? targetLat;
  final double? targetLon;
  final String? offlinePmtilesPath;
  final List<Map<String, dynamic>> tasks;

  const R13RescueNavigationRouteScreen({
    super.key,
    this.taskId = '',
    this.address = '',
    this.targetLat,
    this.targetLon,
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
      final overview = await reliefRepository.mapOverview();
      final rawHazards = (overview['hazards'] as List? ?? []);
      _hazards = rawHazards
          .map((e) => Map<String, dynamic>.from(e as Map))
          .map(
            (h) => MapHazardPoint(
              id: h['id'].toString(),
              latitude: (h['latitude'] as num).toDouble(),
              longitude: (h['longitude'] as num).toDouble(),
              severity: (h['severity'] ?? 'severe').toString(),
              kind: (h['kind'] ?? 'flood_zone').toString(),
              title: (h['title'] ?? '').toString(),
              radiusMetres: (h['radiusMetres'] as num?)?.toInt() ?? 500,
            ),
          )
          .toList();
    } catch (_) {
      // Keep offline fallback if network is unavailable.
    }

    if (mounted) setState(() => _loading = false);
    if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_fetchOriginGps());
    }
  }

  Future<void> _fetchOriginGps({bool interactive = false}) async {
    if (_locatingOrigin) return;
    if (mounted) {
      setState(() => _locatingOrigin = true);
    }
    try {
      final outcome = await PermissionHelper.ensureLocationPermission(
        context,
        rationale:
            'Ứng dụng cần vị trí GPS để hiển thị vị trí xuất phát của đội trên bản đồ hành trình.',
        interactive: interactive,
      );
      if (outcome != PermissionOutcome.granted) {
        if (!mounted) return;
        setState(() {
          _originStatus = outcome == PermissionOutcome.serviceDisabled
              ? 'Định vị GPS đang tắt — chưa hiển thị vị trí xuất phát.'
              : 'Chưa cấp quyền vị trí — bấm "Cập nhật vị trí của tôi" để bật.';
        });
        if (interactive && outcome == PermissionOutcome.denied) {
          showFailure(
            context,
            'Chưa có quyền vị trí để định vị điểm xuất phát.',
          );
        }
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
            'Vị trí của bạn: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _originStatus = 'Chưa lấy được tín hiệu GPS hiện tại.';
      });
      if (interactive) {
        showFailure(context, 'Chưa lấy được vị trí GPS hiện tại. Hãy thử lại.');
      }
    } finally {
      if (mounted) setState(() => _locatingOrigin = false);
    }
  }

  Future<void> _openGoogleMaps() async {
    if (_destLat == null || _destLon == null) {
      showFailure(context, 'Chưa có tọa độ điểm đến để mở chỉ đường.');
      return;
    }
    final agreed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mở dẫn đường Google Maps'),
        content: Text(
          'Lưu ý an toàn: Google Maps không phản ánh các đoạn đường ngập sâu hoặc tắc nghẽn do lũ (${_hazards.length} cảnh báo hiện có trong vùng). Luôn đối chiếu cảnh báo ngập trong ứng dụng khi di chuyển.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Quay lại'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Mở Google Maps'),
          ),
        ],
      ),
    );
    if (agreed != true) return;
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
          'Không mở được Google Maps trên thiết bị này. Đã sao chép tọa độ $_destLat, $_destLon.',
        );
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: '$_destLat,$_destLon'));
      if (mounted) {
        showFailure(
          context,
          'Thiết bị chưa có ứng dụng bản đồ. Đã sao chép tọa độ $_destLat, $_destLon.',
        );
      }
    }
  }

  Future<void> _reportRoadblock() async {
    final result = await showDialog<({String title, String desc})>(
      context: context,
      builder: (_) => const _RoadblockDialog(),
    );
    if (result == null || !mounted) return;
    final lat = _originLat ?? _destLat;
    final lon = _originLon ?? _destLon;
    if (lat == null || lon == null || result.title.length < 2) {
      showFailure(context, 'Thiếu tên đường hoặc tọa độ để gửi cảnh báo.');
      return;
    }
    try {
      await reliefRepository.createHazard({
        'kind': 'road_blocked',
        'severity': 'danger',
        'title': result.title,
        'description': result.desc,
        'latitude': lat,
        'longitude': lon,
      });
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã gửi cảnh báo đường tắc cho các đội khác.'),
            backgroundColor: AppColors.primary,
          ),
        );
      }
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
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
          label: 'Vị trí xuất phát',
          colorHex: '#0284C7',
          radius: 9,
        ),
      if (_destLat != null && _destLon != null)
        MapMarkerPoint(
          id: 'dest',
          latitude: _destLat!,
          longitude: _destLon!,
          label: 'Điểm cần cứu trợ',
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
        title: 'Hành trình cứu trợ',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    VietnamMapWidget(
                      height: 310,
                      centerLat: _destLat ?? _originLat ?? 16.0,
                      centerLon: _destLon ?? _originLon ?? 107.5,
                      zoom: _destLat != null ? 13.5 : 5.5,
                      offlinePmtilesPath: widget.offlinePmtilesPath,
                      markers: markers,
                      hazards: _hazards,
                      routePoints: route,
                    ),
                    const SizedBox(height: 16),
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
                          const SizedBox(height: 6),
                          Text(
                            'Cảnh báo ngập/tắc đang hiệu lực: ${_hazards.length}',
                            style: AppTypography.secondary,
                          ),
                          if (_originStatus != null) ...[
                            const SizedBox(height: 6),
                            Text(_originStatus!, style: AppTypography.secondary),
                          ],
                          const SizedBox(height: 8),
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
                                    : 'Cập nhật vị trí của tôi',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppButton(
                      text: 'Mở chỉ đường Google Maps',
                      icon: Icons.directions,
                      onPressed: _openGoogleMaps,
                    ),
                    const SizedBox(height: 12),
                    AppButton(
                      text: 'Báo đoạn đường ngập sâu / tắc',
                      icon: Icons.warning_amber_outlined,
                      variant: AppButtonVariant.secondary,
                      onPressed: _reportRoadblock,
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

class _RoadblockDialog extends StatefulWidget {
  const _RoadblockDialog();

  @override
  State<_RoadblockDialog> createState() => _RoadblockDialogState();
}

class _RoadblockDialogState extends State<_RoadblockDialog> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Báo đoạn đường ngập sâu / tắc'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(labelText: 'Tên tuyến đường / vị trí'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _descCtrl,
            decoration: const InputDecoration(labelText: 'Mức độ ngập / cản trở'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, (
            title: _titleCtrl.text.trim(),
            desc: _descCtrl.text.trim(),
          )),
          child: const Text('Gửi cảnh báo'),
        ),
      ],
    );
  }
}
