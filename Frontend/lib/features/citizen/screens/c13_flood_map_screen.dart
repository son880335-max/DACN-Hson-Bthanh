import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/place_search.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_presentation.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/widgets/vietnam_map_widget.dart';

class C13FloodMapScreen extends StatefulWidget {
  const C13FloodMapScreen({super.key});

  @override
  State<C13FloodMapScreen> createState() => _C13FloodMapScreenState();
}

class _C13FloodMapScreenState extends State<C13FloodMapScreen> {
  String? _severityFilter; // null, 'light', 'severe', 'danger'
  String? _urgencyFilter;
  String? _typeFilter;
  bool _showWaitingTasks = false;

  List<Map<String, dynamic>> _heatPoints = [];
  List<Map<String, dynamic>> _hazards = [];
  List<Map<String, dynamic>> _waitingTasks = [];
  Map<String, dynamic>? _myRequest;
  String? _generatedAt;
  bool _loading = true;
  bool _wasSignedIn = false;

  bool get _isAdmin => reliefRepository.account?['role'] == 'admin';
  bool get _isRescue => reliefRepository.account?['role'] == 'rescue';

  @override
  void initState() {
    super.initState();
    _wasSignedIn = reliefRepository.signedIn;
    reliefRepository.addListener(_onAuthStateChanged);
    if (reliefRepository.signedIn) {
      reliefRepository.loadCatalogs().then((_) {
        if (mounted) setState(() {});
      });
    }
    _load();
  }

  @override
  void dispose() {
    reliefRepository.removeListener(_onAuthStateChanged);
    super.dispose();
  }

  void _onAuthStateChanged() {
    if (!mounted) return;
    final nowSignedIn = reliefRepository.signedIn;
    if (nowSignedIn != _wasSignedIn) {
      _wasSignedIn = nowSignedIn;
      if (nowSignedIn) {
        reliefRepository.loadCatalogs().then((_) {
          if (mounted) setState(() {});
        });
      }
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final overview = reliefRepository.signedIn
          ? await reliefRepository.mapOverview(
              severity: _severityFilter,
              type: _typeFilter,
              urgency: _urgencyFilter,
            )
          : await reliefRepository.publicMapOverview(
              severity: _severityFilter,
            );
      List<Map<String, dynamic>> waiting = [];
      if (reliefRepository.signedIn && _isRescue && _showWaitingTasks) {
        try {
          waiting = await reliefRepository.mapWaitingTasks();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _heatPoints = (reliefRepository.signedIn && (_isAdmin || _isRescue))
            ? (overview['heatPoints'] as List? ?? [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList()
            : [];
        _myRequest =
            reliefRepository.signedIn && overview['myRequest'] is Map
            ? Map<String, dynamic>.from(overview['myRequest'] as Map)
            : null;
        _hazards = (overview['hazards'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _waitingTasks = waiting;
        _generatedAt = overview['generatedAt']?.toString();
      });
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (_) {
      // Allow graceful display when offline.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reportHazard() async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _HazardReportDialog(isAdmin: _isAdmin),
    );
    if (result == null || !mounted) return;
    final lat = (result['lat'] as num?)?.toDouble();
    final lon = (result['lon'] as num?)?.toDouble();
    final titleText = (result['title'] ?? '').toString().trim();
    final descText = (result['desc'] ?? '').toString().trim();
    if (lat == null || lon == null || titleText.length < 2) {
      showFailure(context, 'Vui lòng nhập tên khu vực và chọn vị trí trên bản đồ.');
      return;
    }
    try {
      await reliefRepository.createHazard({
        'kind': result['kind'] ?? 'road_blocked',
        'severity': result['severity'] ?? 'severe',
        'title': titleText,
        'description': descText,
        'latitude': lat,
        'longitude': lon,
      });
      await _load();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _deactivateHazard(String id) async {
    try {
      await reliefRepository.deactivateHazard(id);
      await _load();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  String _severityLabel(String s) => switch (s) {
    'danger' => 'Nguy hiểm',
    'severe' => 'Ngập nặng',
    _ => 'Ngập nhẹ',
  };

  Color _severityColor(String s) => switch (s) {
    'danger' => AppColors.danger,
    'severe' => const Color(0xFFEA580C),
    _ => const Color(0xFFCA8A04),
  };

  @override
  Widget build(BuildContext context) {
    final markers = <MapMarkerPoint>[
      if (_myRequest != null)
        MapMarkerPoint(
          id: 'my-request',
          latitude: (_myRequest!['latitude'] as num).toDouble(),
          longitude: (_myRequest!['longitude'] as num).toDouble(),
          label: 'Yêu cầu của tôi',
          colorHex: '#0F766E',
          radius: 10,
        ),
      if (_isAdmin || _isRescue)
        for (var i = 0; i < _heatPoints.length; i++)
          MapMarkerPoint(
            id: 'heat-$i',
            latitude: (_heatPoints[i]['latitude'] as num).toDouble(),
            longitude: (_heatPoints[i]['longitude'] as num).toDouble(),
            label: '${_heatPoints[i]['requestCount']} yêu cầu (~1.1 km)',
            colorHex: _heatPoints[i]['urgency'] == 'Khẩn cấp'
                ? '#DC2626'
                : '#F97316',
            radius: 12,
          ),
      for (final t in _waitingTasks)
        MapMarkerPoint(
          id: 'wait-${t['id']}',
          latitude: (t['latitude'] as num).toDouble(),
          longitude: (t['longitude'] as num).toDouble(),
          label: 'Chờ cứu trợ (${t['people']} người)',
          colorHex: '#0284C7',
          radius: 9,
        ),
    ];

    final hazardPoints = [
      for (final h in _hazards)
        MapHazardPoint(
          id: h['id'].toString(),
          latitude: (h['latitude'] as num).toDouble(),
          longitude: (h['longitude'] as num).toDouble(),
          severity: (h['severity'] ?? 'light').toString(),
          kind: (h['kind'] ?? 'flood_zone').toString(),
          title: (h['title'] ?? '').toString(),
          radiusMetres: (h['radiusMetres'] as num?)?.toInt() ?? 500,
        ),
    ];

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Bản đồ vùng ngập & cứu trợ',
        showBackButton: Navigator.of(context).canPop(),
        actions: [
          if (_isAdmin || _isRescue)
            IconButton(
              tooltip: 'Thêm cảnh báo vùng ngập',
              icon: const Icon(Icons.add_location_alt_outlined),
              onPressed: _reportHazard,
            ),
          IconButton(
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              color: AppColors.surface,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final entry in <String?, String>{
                      null: 'Mọi mức ngập',
                      'light': 'Ngập nhẹ',
                      'severe': 'Ngập nặng',
                      'danger': 'Nguy hiểm',
                    }.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(entry.value),
                          selected: _severityFilter == entry.key,
                          onSelected: (_) {
                            setState(() => _severityFilter = entry.key);
                            _load();
                          },
                        ),
                      ),
                    if (_isRescue)
                      FilterChip(
                        label: const Text('Nhiệm vụ chờ'),
                        selected: _showWaitingTasks,
                        onSelected: (v) {
                          setState(() => _showWaitingTasks = v);
                          _load();
                        },
                      ),
                    if (_isAdmin || _isRescue) ...[
                      const SizedBox(width: 8),
                      DropdownButton<String?>(
                        value:
                            reliefRepository.urgencyLevels.contains(
                              _urgencyFilter,
                            )
                            ? _urgencyFilter
                            : null,
                        hint: const Text('Khẩn cấp'),
                        underline: const SizedBox.shrink(),
                        items: [
                          const DropdownMenuItem(
                            value: null,
                            child: Text('Mọi mức độ'),
                          ),
                          for (final lvl in reliefRepository.urgencyLevels)
                            DropdownMenuItem(value: lvl, child: Text(lvl)),
                        ],
                        onChanged: (v) {
                          setState(() => _urgencyFilter = v);
                          _load();
                        },
                      ),
                      const SizedBox(width: 8),
                      DropdownButton<String?>(
                        value:
                            reliefRepository.reliefTypes.contains(_typeFilter)
                            ? _typeFilter
                            : null,
                        hint: const Text('Nhu cầu'),
                        underline: const SizedBox.shrink(),
                        items: [
                          const DropdownMenuItem(
                            value: null,
                            child: Text('Mọi nhu cầu'),
                          ),
                          for (final rt in reliefRepository.reliefTypes)
                            DropdownMenuItem(value: rt, child: Text(rt)),
                        ],
                        onChanged: (v) {
                          setState(() => _typeFilter = v);
                          _load();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  VietnamMapWidget(
                    height: (MediaQuery.sizeOf(context).height * 0.54)
                        .clamp(360.0, 520.0),
                    centerLat: hazardPoints.isNotEmpty
                        ? hazardPoints.first.latitude
                        : (_myRequest?['latitude'] as num?)?.toDouble() ?? 13.8,
                    centerLon: hazardPoints.isNotEmpty
                        ? hazardPoints.first.longitude
                        : (_myRequest?['longitude'] as num?)?.toDouble() ??
                              111.0,
                    zoom: (hazardPoints.isNotEmpty || _myRequest != null)
                        ? 11.0
                        : 4.6,
                    markers: markers,
                    hazards: hazardPoints,
                  ),
                  if (_generatedAt != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Cập nhật: ${formatTimestamp(_generatedAt)}',
                      style: AppTypography.secondary.copyWith(fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    'Cảnh báo ngập & tuyến đường (${_hazards.length})',
                    style: AppTypography.sectionTitle,
                  ),
                  const SizedBox(height: 8),
                  if (_hazards.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Text(
                        'Hiện chưa có cảnh báo ngập đang hiệu lực.',
                        style: AppTypography.secondary,
                      ),
                    ),
                  for (final h in _hazards)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            h['kind'] == 'road_blocked'
                                ? Icons.wrong_location_outlined
                                : Icons.water_drop_outlined,
                            color: _severityColor((h['severity'] ?? '').toString()),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${h['title']} (${_severityLabel((h['severity'] ?? '').toString())})',
                                  style: AppTypography.cardTitle,
                                ),
                                if ((h['description'] ?? '').toString().isNotEmpty)
                                  Text('${h['description']}', style: AppTypography.body),
                                Text(
                                  'Cập nhật: ${formatTimestamp(h['updatedAt'])}',
                                  style: AppTypography.secondary.copyWith(fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          if (_isAdmin)
                            IconButton(
                              tooltip: 'Gỡ vùng ngập hết hiệu lực',
                              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                              onPressed: () => _deactivateHazard(h['id']),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HazardReportDialog extends StatefulWidget {
  const _HazardReportDialog({required this.isAdmin});
  final bool isAdmin;

  @override
  State<_HazardReportDialog> createState() => _HazardReportDialogState();
}

class _HazardReportDialogState extends State<_HazardReportDialog> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _placeSearchCtrl = TextEditingController();
  late String _kind = widget.isAdmin ? 'flood_zone' : 'road_blocked';
  String _severity = 'severe';
  double? _pointLat;
  double? _pointLon;
  List<PlaceSuggestion> _suggestions = const [];
  bool _searching = false;
  String? _searchError;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _placeSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchPlace() async {
    final q = _placeSearchCtrl.text.trim();
    if (q.length < 2) {
      setState(() => _searchError = 'Nhập ít nhất 2 ký tự để tìm địa điểm.');
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final results = await placeSearchService.search(q);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _searching = false;
        if (results.isEmpty) {
          _searchError = 'Không tìm thấy. Hãy chạm trực tiếp lên bản đồ để ghim.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSave =
        _pointLat != null &&
        _pointLon != null &&
        _titleCtrl.text.trim().length >= 2;
    return AlertDialog(
      title: Text(
        widget.isAdmin ? 'Thêm vùng ngập / cảnh báo' : 'Báo đoạn đường ngập/tắc',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _kind,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: 'flood_zone',
                    child: Text('Vùng ngập lụt', overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 'road_blocked',
                    child: Text(
                      'Đoạn đường ngập sâu / tắc',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _kind = v);
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _severity,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(
                    value: 'light',
                    child: Text('Ngập nhẹ', overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 'severe',
                    child: Text('Ngập nặng', overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 'danger',
                    child: Text('Nguy hiểm', overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _severity = v);
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _titleCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Tên khu vực / tuyến đường',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _descCtrl,
                decoration: const InputDecoration(labelText: 'Mô tả mức ngập'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _placeSearchCtrl,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _searchPlace(),
                      decoration: const InputDecoration(
                        hintText: 'Tìm địa điểm để ghim trên bản đồ...',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: 'Tìm địa điểm',
                    onPressed: _searching ? null : _searchPlace,
                    icon: _searching
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search),
                  ),
                ],
              ),
              if (_suggestions.isNotEmpty) ...[
                const SizedBox(height: 6),
                Material(
                  color: AppColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 130),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: AppColors.borderSubtle),
                      itemBuilder: (context, index) {
                        final s = _suggestions[index];
                        return ListTile(
                          dense: true,
                          title: Text(
                            s.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.secondary.copyWith(
                              color: AppColors.textPrimary,
                            ),
                          ),
                          onTap: () => setState(() {
                            _pointLat = s.latitude;
                            _pointLon = s.longitude;
                            _suggestions = const [];
                            _searchError = null;
                            if (_titleCtrl.text.trim().isEmpty) {
                              _titleCtrl.text =
                                  s.displayName.split(',').first.trim();
                            }
                          }),
                        );
                      },
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              VietnamMapWidget(
                height: 200,
                centerLat: _pointLat ?? 16.0,
                centerLon: _pointLon ?? 107.5,
                zoom: _pointLat != null ? 13.5 : 5.0,
                markers: [
                  if (_pointLat != null && _pointLon != null)
                    MapMarkerPoint(
                      id: 'hazard-pin',
                      latitude: _pointLat!,
                      longitude: _pointLon!,
                      label: _titleCtrl.text.trim().isEmpty
                          ? 'Vị trí cảnh báo'
                          : _titleCtrl.text.trim(),
                      colorHex: '#DC2626',
                      radius: 10,
                    ),
                ],
                onTap: (lat, lon) => setState(() {
                  _pointLat = lat;
                  _pointLon = lon;
                  _searchError = null;
                }),
              ),
              const SizedBox(height: 6),
              Text(
                _pointLat != null
                    ? 'Đã ghim vị trí cảnh báo trên bản đồ.'
                    : 'Chạm lên bản đồ hoặc tìm địa điểm để chọn vị trí.',
                style: AppTypography.secondary.copyWith(
                  fontSize: 12,
                  color: _pointLat != null
                      ? AppColors.primary
                      : AppColors.textSecondary,
                ),
              ),
              if (_searchError != null) ...[
                const SizedBox(height: 4),
                Text(
                  _searchError!,
                  style: const TextStyle(color: AppColors.danger, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          onPressed: canSave
              ? () => Navigator.pop(context, {
                    'kind': _kind,
                    'severity': _severity,
                    'title': _titleCtrl.text,
                    'desc': _descCtrl.text,
                    'lat': _pointLat,
                    'lon': _pointLon,
                  })
              : null,
          child: const Text('Lưu cảnh báo'),
        ),
      ],
    );
  }
}
