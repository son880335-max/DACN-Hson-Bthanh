import 'dart:async';

import 'package:flutter/material.dart';

import '../data/place_search.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'vietnam_map_widget.dart';

class PickedLocation {
  const PickedLocation(
    this.latitude,
    this.longitude, {
    this.source = 'pin',
    this.label,
  });

  final double latitude;
  final double longitude;
  final String source;
  final String? label;
}

class LocationPicker extends StatefulWidget {
  const LocationPicker({
    super.key,
    this.latitude,
    this.longitude,
    this.source = 'pin',
    this.accuracyMetres,
  });

  final double? latitude;
  final double? longitude;
  final String source;
  final double? accuracyMetres;

  @override
  State<LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<LocationPicker> {
  double? _pointLat;
  double? _pointLon;
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<PlaceSuggestion> _suggestions = const [];
  bool _searching = false;
  String? _pickedLabel;
  String? _error;
  late String _source;
  double? _customZoom;

  @override
  void initState() {
    super.initState();
    _source = widget.source;
    _pointLat = widget.latitude;
    _pointLon = widget.longitude;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _choose(double latitude, double longitude, {String? label, double? zoom}) {
    FocusScope.of(context).unfocus();
    setState(() {
      _pointLat = latitude;
      _pointLon = longitude;
      _source = 'pin';
      _pickedLabel = label;
      _customZoom = zoom;
      _suggestions = const [];
      _error = null;
    });
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.length < 2) {
      if (_suggestions.isNotEmpty || _error != null) {
        setState(() {
          _suggestions = const [];
          _error = null;
        });
      }
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _searchPlaces(silentMinLength: true);
    });
  }

  Future<void> _searchPlaces({bool silentMinLength = false}) async {
    final query = _searchCtrl.text.trim();
    if (query.length < 2) {
      if (!silentMinLength) {
        setState(() => _error = 'Nhập ít nhất 2 ký tự để tìm địa điểm.');
      }
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await placeSearchService.search(query);
      if (!mounted) return;
      setState(() {
        _suggestions = results;
        _searching = false;
        if (results.isEmpty) {
          _error = 'Không tìm thấy địa điểm phù hợp. Bạn có thể chạm trực tiếp lên bản đồ.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = e.toString();
      });
    }
  }

  void _confirm() {
    final lat = _pointLat;
    final lon = _pointLon;
    if (lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180) {
      setState(() => _error = 'Hãy tìm địa điểm hoặc chạm trực tiếp lên bản đồ để ghim.');
      return;
    }
    Navigator.pop(
      context,
      PickedLocation(lat, lon, source: _source, label: _pickedLabel),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasPin = _pointLat != null && _pointLon != null;
    return Dialog.fullscreen(
      child: Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.textPrimary,
          elevation: 0,
          leading: IconButton(
            tooltip: 'Đóng',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text(
            widget.source == 'gps' ? 'Kiểm tra vị trí' : 'Chọn vị trí trên bản đồ',
            style: AppTypography.cardTitle,
          ),
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: AppColors.surface,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchCtrl,
                            textInputAction: TextInputAction.search,
                            onChanged: _onSearchChanged,
                            onSubmitted: (_) => _searchPlaces(),
                            decoration: InputDecoration(
                              hintText: 'Tìm tên đường, xã/phường, tỉnh...',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _searchCtrl.text.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Xóa',
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() {
                                          _suggestions = const [];
                                          _error = null;
                                        });
                                      },
                                    )
                                  : null,
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _searching ? null : () => _searchPlaces(),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(64, 48),
                          ),
                          child: _searching
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Tìm'),
                        ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _error!,
                        style: const TextStyle(color: AppColors.danger, fontSize: 13),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) => VietnamMapWidget(
                        height: constraints.maxHeight,
                        centerLat: _pointLat ?? 16.0,
                        centerLon: _pointLon ?? 107.5,
                        zoom: _customZoom ?? (hasPin ? 14.5 : 5.2),
                        markers: [
                          if (hasPin)
                            MapMarkerPoint(
                              id: 'picked-pin',
                              latitude: _pointLat!,
                              longitude: _pointLon!,
                              label: _pickedLabel ?? 'Vị trí đã chọn',
                              colorHex: '#DC2626',
                              radius: 10,
                            ),
                        ],
                        onTap: (lat, lon) => _choose(lat, lon),
                      ),
                    ),
                    if (_suggestions.isNotEmpty)
                      Positioned(
                        top: 8,
                        left: 12,
                        right: 12,
                        child: Material(
                          elevation: 4,
                          color: AppColors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: AppColors.borderSubtle),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 240),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: _suggestions.length,
                              separatorBuilder: (_, __) => const Divider(
                                height: 1,
                                color: AppColors.borderSubtle,
                              ),
                              itemBuilder: (context, index) {
                                final s = _suggestions[index];
                                return ListTile(
                                  dense: true,
                                  leading: const Icon(
                                    Icons.place_outlined,
                                    color: AppColors.primary,
                                    size: 20,
                                  ),
                                  title: Text(
                                    s.displayName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.secondary.copyWith(
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  onTap: () {
                                    _searchCtrl.text = s.displayName;
                                    _choose(
                                      s.latitude,
                                      s.longitude,
                                      label: s.displayName,
                                      zoom: 14.5,
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                color: AppColors.surface,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasPin
                          ? (_pickedLabel != null
                              ? _pickedLabel!
                              : 'Đã ghim vị trí: ${_pointLat!.toStringAsFixed(5)}, ${_pointLon!.toStringAsFixed(5)}')
                          : 'Chạm trực tiếp lên bản đồ hoặc tìm địa điểm ở trên',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.secondaryMedium.copyWith(
                        color: hasPin ? AppColors.primaryDark : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: hasPin ? _confirm : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: const Text('Xác nhận vị trí này'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
