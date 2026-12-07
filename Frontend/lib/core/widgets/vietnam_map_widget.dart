import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

class MapMarkerPoint {
  const MapMarkerPoint({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.label,
    this.colorHex = '#DC2626',
    this.radius = 8.0,
  });
  final String id;
  final double latitude;
  final double longitude;
  final String label;
  final String colorHex;
  final double radius;
}

class MapHazardPoint {
  const MapHazardPoint({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.severity,
    required this.kind,
    required this.title,
    this.radiusMetres = 500,
  });
  final String id;
  final double latitude;
  final double longitude;
  final String severity; // 'light' | 'severe' | 'danger'
  final String kind; // 'flood_zone' | 'road_blocked'
  final String title;
  final int radiusMetres;
}

bool _isHeadlessFlutterTest() {
  if (kIsWeb) return false;
  try {
    return Platform.environment.containsKey('FLUTTER_TEST');
  } catch (_) {
    return false;
  }
}

class VietnamMapWidget extends StatefulWidget {
  const VietnamMapWidget({
    super.key,
    this.centerLat = 13.8,
    this.centerLon = 111.0,
    this.zoom = 4.6,
    this.cameraRevision = 0,
    this.showHazardLegend = false,
    this.offlinePmtilesPath,
    this.markers = const [],
    this.hazards = const [],
    this.routePoints = const [],
    this.onTap,
    this.height = 300,
  });

  final double centerLat;
  final double centerLon;
  final double zoom;
  final int cameraRevision;
  final bool showHazardLegend;
  final String? offlinePmtilesPath;
  final List<MapMarkerPoint> markers;
  final List<MapHazardPoint> hazards;
  final List<List<double>> routePoints;
  final void Function(double lat, double lon)? onTap;
  final double height;

  /// Writes the local MapLibre style file and returns its absolute file path
  /// (starting with `/`) so `MapLibreMap` loads `fromUri("file://" + path)`
  /// instead of treating `file://` as a Flutter asset key.
  static Future<String> resolveLocalStylePath({
    Future<Directory> Function()? directoryResolver,
  }) async {
    final raw = await rootBundle.loadString(
      'assets/geojson/vietnam_liberty_style.json',
    );
    final dir = await (directoryResolver ?? getApplicationDocumentsDirectory)();
    final styleDir = Directory(p.join(dir.path, 'map_styles'));
    if (!await styleDir.exists()) {
      await styleDir.create(recursive: true);
    }
    final file = File(p.join(styleDir.path, 'vietnam_liberty_style.json'));
    await file.writeAsString(raw, flush: true);
    return file.path;
  }

  /// Resolves the MapLibre style URI so offline regions and live maps share the
  /// exact same tile cache (supports `--dart-define=MAP_STYLE_URL=...` for VietMap/Goong).
  static Future<String> resolveLocalStyleUri({
    Future<Directory> Function()? directoryResolver,
  }) async {
    const customStyleUrl = String.fromEnvironment('MAP_STYLE_URL');
    if (customStyleUrl.isNotEmpty) return customStyleUrl;
    final path = await resolveLocalStylePath(
      directoryResolver: directoryResolver,
    );
    return Uri.file(path).toString();
  }

  @override
  State<VietnamMapWidget> createState() => _VietnamMapWidgetState();
}

class _VietnamMapWidgetState extends State<VietnamMapWidget> {
  MapLibreMapController? _controller;
  bool _styleReady = false;
  String? _styleString;
  LatLng? _pendingCenter;
  double? _pendingZoom;
  final Set<String> _addedSources = {};

  @override
  void initState() {
    super.initState();
    if (!_isHeadlessFlutterTest()) {
      _loadStyle();
    }
  }

  Future<void> _loadStyle() async {
    final s = await _buildStyleString();
    if (!mounted) return;
    setState(() {
      _styleReady = false;
      _addedSources.clear();
      _styleString = s;
    });
  }

  Future<String> _buildStyleString() async {
    const customStyleUrl = String.fromEnvironment('MAP_STYLE_URL');
    if (widget.offlinePmtilesPath == null && customStyleUrl.isNotEmpty) {
      return customStyleUrl;
    }

    final pmtilesPath = widget.offlinePmtilesPath;
    if (pmtilesPath != null && pmtilesPath.isNotEmpty) {
      return jsonEncode({
        'version': 8,
        'name': 'Vietnam Relief Offline PMTiles',
        'sources': {
          'offline_vn': {
            'type': 'vector',
            'url': 'pmtiles://file://$pmtilesPath',
          },
        },
        'layers': [
          {
            'id': 'background',
            'type': 'background',
            'paint': {'background-color': '#DCEEF2'},
          },
          {
            'id': 'vn-water',
            'type': 'fill',
            'source': 'offline_vn',
            'source-layer': 'water',
            'paint': {'fill-color': '#A5D8F3'},
          },
          {
            'id': 'vn-roads',
            'type': 'line',
            'source': 'offline_vn',
            'source-layer': 'transportation',
            'paint': {'line-color': '#94A3B8', 'line-width': 1.2},
          },
        ],
      });
    }

    const tileUrl = String.fromEnvironment('MAP_TILE_URL', defaultValue: '');
    if (tileUrl.isNotEmpty) {
      return jsonEncode({
        'version': 8,
        'name': 'Vietnam Relief Raster Style',
        'sources': {
          'vn_tiles': {
            'type': 'raster',
            'tiles': [tileUrl],
            'tileSize': 256,
          },
        },
        'layers': [
          {
            'id': 'background',
            'type': 'background',
            'paint': {'background-color': '#DCEEF2'},
          },
          {
            'id': 'vn-raster-layer',
            'type': 'raster',
            'source': 'vn_tiles',
          },
        ],
      });
    }

    try {
      if (widget.offlinePmtilesPath == null) {
        return await VietnamMapWidget.resolveLocalStylePath();
      }
      return await rootBundle.loadString(
        'assets/geojson/vietnam_liberty_style.json',
      );
    } catch (_) {
      try {
        return await rootBundle.loadString(
          'assets/geojson/vietnam_liberty_style.json',
        );
      } catch (_) {}
      return jsonEncode({
        'version': 8,
        'name': 'Vietnam Fallback Vector Style',
        'glyphs': 'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf',
        'sources': {
          'openmaptiles': {
            'type': 'vector',
            'url': 'https://tiles.openfreemap.org/planet',
          },
        },
        'layers': [
          {
            'id': 'background',
            'type': 'background',
            'paint': {'background-color': '#DCEEF2'},
          },
          {
            'id': 'water',
            'type': 'fill',
            'source': 'openmaptiles',
            'source-layer': 'water',
            'paint': {'fill-color': '#A5D8F3'},
          },
          {
            'id': 'roads',
            'type': 'line',
            'source': 'openmaptiles',
            'source-layer': 'transportation',
            'paint': {'line-color': '#94A3B8', 'line-width': 1.2},
          },
        ],
      });
    }
  }

  @override
  void didUpdateWidget(covariant VietnamMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offlinePmtilesPath != widget.offlinePmtilesPath &&
        !_isHeadlessFlutterTest()) {
      _loadStyle();
      return;
    }
    final moved = oldWidget.cameraRevision != widget.cameraRevision ||
        (oldWidget.centerLat - widget.centerLat).abs() > 0.0001 ||
        (oldWidget.centerLon - widget.centerLon).abs() > 0.0001 ||
        (oldWidget.zoom - widget.zoom).abs() > 0.05;
    if (moved) {
      if (_styleReady && _controller != null) {
        _pendingCenter = null;
        _pendingZoom = null;
        _controller!.animateCamera(
          CameraUpdate.newLatLngZoom(
            LatLng(widget.centerLat, widget.centerLon),
            widget.zoom,
          ),
        );
      } else {
        _pendingCenter = LatLng(widget.centerLat, widget.centerLon);
        _pendingZoom = widget.zoom;
      }
    }
    if (_styleReady && _controller != null) {
      _syncOverlays(_controller!);
    }
  }

  Future<void> _onStyleLoaded() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    _styleReady = true;
    _addedSources.clear();
    if (_pendingCenter != null) {
      await ctrl.moveCamera(
        CameraUpdate.newLatLngZoom(
          _pendingCenter!,
          _pendingZoom ?? widget.zoom,
        ),
      );
      _pendingCenter = null;
      _pendingZoom = null;
    }

    try {
      final raw = await rootBundle.loadString(
        'assets/geojson/vietnam_sovereignty.geojson',
      );
      final geojson = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      await ctrl.addGeoJsonSource('vn-sovereignty', geojson);
      await ctrl.addSymbolLayer(
        'vn-sovereignty',
        'vn-sovereignty-labels',
        const SymbolLayerProperties(
          textField: ['get', 'name'],
          textFont: ['Noto Sans Bold'],
          textSize: 13.0,
          textColor: '#0F4C81',
          textHaloColor: '#FFFFFF',
          textHaloWidth: 2.0,
          textAllowOverlap: true,
          textIgnorePlacement: true,
        ),
        filter: [
          'in',
          ['get', 'kind'],
          [
            'literal',
            ['archipelago_label', 'sea_label'],
          ],
        ],
      );
      await ctrl.addCircleLayer(
        'vn-sovereignty',
        'vn-island-dots',
        const CircleLayerProperties(
          circleRadius: 4.5,
          circleColor: '#0F4C81',
          circleStrokeColor: '#FFFFFF',
          circleStrokeWidth: 1.5,
        ),
        filter: ['==', ['get', 'kind'], 'island'],
        minzoom: 5.5,
      );
      await ctrl.addSymbolLayer(
        'vn-sovereignty',
        'vn-island-labels',
        const SymbolLayerProperties(
          textField: ['get', 'name'],
          textFont: ['Noto Sans Bold'],
          textSize: 11.5,
          textColor: '#0F4C81',
          textHaloColor: '#FFFFFF',
          textHaloWidth: 1.5,
          textOffset: [0.0, 1.0],
        ),
        filter: ['==', ['get', 'kind'], 'island'],
        minzoom: 6.2,
      );
    } catch (_) {
      // Ignore if offline or style callback mocked.
    }
    await _syncOverlays(ctrl);
  }

  Map<String, dynamic> _markersGeoJson() => {
    'type': 'FeatureCollection',
    'features': [
      for (final m in widget.markers)
        {
          'type': 'Feature',
          'id': m.id,
          'properties': {
            'id': m.id,
            'label': m.label,
            'color': m.colorHex,
            'radius': m.radius,
          },
          'geometry': {
            'type': 'Point',
            'coordinates': [m.longitude, m.latitude],
          },
        },
    ],
  };

  List<List<double>> _circlePolygonRing(
    double lat,
    double lon,
    int radiusMetres, {
    int steps = 36,
  }) {
    final safeRadius = radiusMetres.clamp(250, 50000).toDouble();
    final latRad = lat * math.pi / 180.0;
    final degLat = safeRadius / 111320.0;
    final degLon = safeRadius / (111320.0 * math.cos(latRad).abs().clamp(0.1, 1.0));
    final ring = <List<double>>[];
    for (var i = 0; i <= steps; i++) {
      final theta = (2.0 * math.pi * i) / steps;
      ring.add([
        lon + degLon * math.cos(theta),
        lat + degLat * math.sin(theta),
      ]);
    }
    return ring;
  }

  String _hazardColorHex(String severity) => switch (severity) {
    'danger' => '#DC2626',
    'severe' => '#EA580C',
    _ => '#CA8A04',
  };

  Map<String, dynamic> _hazardPolygonsGeoJson() => {
    'type': 'FeatureCollection',
    'features': [
      for (final h in widget.hazards)
        {
          'type': 'Feature',
          'id': 'poly-${h.id}',
          'properties': {
            'id': h.id,
            'title': h.title,
            'severity': h.severity,
            'color': _hazardColorHex(h.severity),
          },
          'geometry': {
            'type': 'Polygon',
            'coordinates': [
              _circlePolygonRing(h.latitude, h.longitude, h.radiusMetres),
            ],
          },
        },
    ],
  };

  Map<String, dynamic> _hazardsGeoJson() => {
    'type': 'FeatureCollection',
    'features': [
      for (final h in widget.hazards)
        {
          'type': 'Feature',
          'id': h.id,
          'properties': {
            'id': h.id,
            'title': h.title,
            'severity': h.severity,
            'color': _hazardColorHex(h.severity),
          },
          'geometry': {
            'type': 'Point',
            'coordinates': [h.longitude, h.latitude],
          },
        },
    ],
  };

  Map<String, dynamic> _routeGeoJson() => {
    'type': 'FeatureCollection',
    'features': widget.routePoints.length < 2
        ? []
        : [
            {
              'type': 'Feature',
              'properties': {},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final pt in widget.routePoints) [pt[1], pt[0]],
                ],
              },
            },
          ],
  };

  Future<void> _syncOverlays(MapLibreMapController ctrl) async {
    try {
      await _upsertSource(
        ctrl,
        'relief-hazard-zones',
        _hazardPolygonsGeoJson(),
        () async {
          await ctrl.addFillLayer(
            'relief-hazard-zones',
            'relief-hazard-zones-fill',
            const FillLayerProperties(
              fillColor: ['get', 'color'],
              fillOpacity: 0.32,
            ),
          );
          await ctrl.addLineLayer(
            'relief-hazard-zones',
            'relief-hazard-zones-outline',
            const LineLayerProperties(
              lineColor: ['get', 'color'],
              lineWidth: 2.6,
              lineOpacity: 0.9,
            ),
          );
        },
      );
      await _upsertSource(ctrl, 'relief-hazards', _hazardsGeoJson(), () async {
        await ctrl.addCircleLayer(
          'relief-hazards',
          'relief-hazards-halo',
          const CircleLayerProperties(
            circleColor: ['get', 'color'],
            circleRadius: 16.0,
            circleOpacity: 0.28,
          ),
        );
        await ctrl.addCircleLayer(
          'relief-hazards',
          'relief-hazards-layer',
          const CircleLayerProperties(
            circleColor: ['get', 'color'],
            circleRadius: 7.5,
            circleOpacity: 1.0,
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 2.4,
          ),
        );
        await ctrl.addSymbolLayer(
          'relief-hazards',
          'relief-hazards-labels',
          const SymbolLayerProperties(
            textField: ['get', 'title'],
            textFont: ['Noto Sans Bold'],
            textSize: 12.0,
            textColor: '#1E293B',
            textHaloColor: '#FFFFFF',
            textHaloWidth: 2.0,
            textOffset: [0.0, 1.4],
          ),
        );
      });
      await _upsertSource(ctrl, 'relief-route', _routeGeoJson(), () async {
        await ctrl.addLineLayer(
          'relief-route',
          'relief-route-layer',
          const LineLayerProperties(
            lineColor: '#0284C7',
            lineWidth: 4.0,
          ),
        );
      });
      await _upsertSource(ctrl, 'relief-markers', _markersGeoJson(), () async {
        await ctrl.addCircleLayer(
          'relief-markers',
          'relief-markers-layer',
          const CircleLayerProperties(
            circleColor: ['get', 'color'],
            circleRadius: ['get', 'radius'],
            circleStrokeColor: '#FFFFFF',
            circleStrokeWidth: 2.0,
          ),
        );
      });
    } catch (_) {}
  }

  Future<void> _upsertSource(
    MapLibreMapController ctrl,
    String sourceId,
    Map<String, dynamic> geojson,
    Future<void> Function() createLayers,
  ) async {
    if (_addedSources.contains(sourceId)) {
      await ctrl.setGeoJsonSource(sourceId, geojson);
    } else {
      await ctrl.addGeoJsonSource(sourceId, geojson);
      await createLayers();
      _addedSources.add(sourceId);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isHeadlessFlutterTest()) {
      return GestureDetector(
        onTapUp: (details) =>
            widget.onTap?.call(widget.centerLat, widget.centerLon),
        child: Container(
          key: const ValueKey('vietnam-map-test-canvas'),
          height: widget.height,
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFDCEEF2),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.offlinePmtilesPath != null
                    ? 'Bản đồ MapLibre ngoại tuyến (.pmtiles)'
                    : 'Bản đồ MapLibre Việt Nam',
                style: AppTypography.cardTitle,
              ),
              const SizedBox(height: 4),
              Text(
                'Biển Đông • Quần đảo Hoàng Sa (Việt Nam) • Quần đảo Trường Sa (Việt Nam)',
                style: AppTypography.secondary.copyWith(fontSize: 12),
              ),
              const SizedBox(height: 8),
              Text(
                'Điểm hiển thị: ${widget.markers.length} • Vùng cảnh báo: ${widget.hazards.length}',
                style: AppTypography.body,
              ),
            ],
          ),
        ),
      );
    }

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          children: [
            if (_styleString == null)
              Container(
                color: const Color(0xFFDCEEF2),
                child: const Center(child: CircularProgressIndicator()),
              )
            else
              MapLibreMap(
                initialCameraPosition: CameraPosition(
                  target: LatLng(widget.centerLat, widget.centerLon),
                  zoom: widget.zoom,
                ),
                styleString: _styleString!,
                onMapCreated: (ctrl) => _controller = ctrl,
                onStyleLoadedCallback: _onStyleLoaded,
                onMapClick: (_, coords) =>
                    widget.onTap?.call(coords.latitude, coords.longitude),
                myLocationEnabled: false,
                attributionEnabled: false,
                gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                  Factory<OneSequenceGestureRecognizer>(
                    () => EagerGestureRecognizer(),
                  ),
                },
              ),
            if (widget.showHazardLegend)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _LegendDot(color: Color(0xFFDC2626), label: 'Nguy hiểm'),
                      SizedBox(width: 8),
                      _LegendDot(color: Color(0xFFEA580C), label: 'Ngập nặng'),
                      SizedBox(width: 8),
                      _LegendDot(color: Color(0xFFCA8A04), label: 'Ngập nhẹ'),
                    ],
                  ),
                ),
              ),
            Positioned(
              left: 8,
              bottom: 8,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    widget.offlinePmtilesPath != null
                        ? 'Bản đồ ngoại tuyến • © OpenStreetMap'
                        : '© OpenFreeMap • © OpenStreetMap',
                    style: const TextStyle(
                      fontSize: 10,
                      color: Color(0xFF334155),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1E293B),
          ),
        ),
      ],
    );
  }
}
