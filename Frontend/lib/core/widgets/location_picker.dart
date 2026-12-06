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
  List<PlaceSuggestion> _suggestions = const [];
  bool _searching = false;
  String? _pickedLabel;
  String? _error;
  late String _source;

  @override
  void initState() {
    super.initState();
    _source = widget.source;
    _pointLat = widget.latitude;
    _pointLon = widget.longitude;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _choose(double latitude, double longitude, {String? label}) {
    setState(() {
      _pointLat = latitude;
      _pointLon = longitude;
      _source = 'pin';
      _pickedLabel = label;
      _suggestions = const [];
      _error = null;
    });
  }

  Future<void> _searchPlaces() async {
    final query = _searchCtrl.text.trim();
    if (query.length < 2) {
      setState(() => _error = 'Nhập ít nhất 2 ký tự để tìm địa điểm.');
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
          _error = 'Không tìm thấy địa điểm phù hợp. Hãy chạm trực tiếp lên bản đồ.';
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
      setState(() => _error = 'Chạm lên bản đồ hoặc tìm địa điểm để chọn vị trí.');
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
    return AlertDialog(
      title: Text(
        widget.source == 'gps'
            ? 'Kiểm tra vị trí GPS'
            : 'Chọn vị trí cần cứu trợ',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Chạm lên bản đồ để ghim vị trí hoặc nhập tên địa điểm để tìm nhanh.',
                style: AppTypography.secondary,
              ),
              if (widget.accuracyMetres?.isFinite == true) ...[
                const SizedBox(height: 4),
                Text(
                  'Sai số GPS khoảng ${widget.accuracyMetres!.round()} m. Chạm bản đồ để chỉnh lại nếu cần.',
                  style: AppTypography.secondary.copyWith(fontSize: 13),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _searchPlaces(),
                      decoration: const InputDecoration(
                        hintText: 'Tìm tên đường, xã/phường, địa điểm...',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Tìm địa điểm',
                    onPressed: _searching ? null : _searchPlaces,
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
                    borderRadius: BorderRadius.circular(10),
                    side: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, color: AppColors.borderSubtle),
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
                            );
                          },
                        );
                      },
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              VietnamMapWidget(
                height: 260,
                centerLat: _pointLat ?? 16.0,
                centerLon: _pointLon ?? 107.5,
                zoom: hasPin ? 14.5 : 5.2,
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
              const SizedBox(height: 8),
              if (hasPin)
                Text(
                  _pickedLabel != null
                      ? 'Đã chọn: $_pickedLabel'
                      : 'Đã ghim vị trí trên bản đồ.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.secondaryMedium.copyWith(
                    color: AppColors.primary,
                    fontSize: 13,
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Quay lại'),
        ),
        ElevatedButton(
          onPressed: hasPin ? _confirm : null,
          child: const Text('Xác nhận vị trí'),
        ),
      ],
    );
  }
}
