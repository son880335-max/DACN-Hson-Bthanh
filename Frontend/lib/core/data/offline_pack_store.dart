import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'vietnam_regions.dart';

class DownloadedMapPack {
  const DownloadedMapPack({
    required this.filename,
    required this.path,
    required this.sizeBytes,
    required this.modifiedAt,
    this.province = '',
    this.regionId,
    this.centerLat,
    this.centerLon,
    this.isComplete = true,
  });

  final String filename;
  final String path;
  final int sizeBytes;
  final DateTime modifiedAt;
  final String province;
  final int? regionId;
  final double? centerLat;
  final double? centerLon;
  final bool isComplete;
}

class OfflinePackStore {
  OfflinePackStore({
    Future<Directory> Function()? directoryResolver,
    http.Client? client,
  }) : _resolveDirectory = directoryResolver ?? getApplicationDocumentsDirectory,
       _client = client ?? http.Client();

  final Future<Directory> Function() _resolveDirectory;
  final http.Client _client;

  static bool isValidFilename(String filename) =>
      RegExp(r'^[a-z0-9-]+\.pmtiles$').hasMatch(filename);

  Future<Directory> _packsDir() async {
    final base = await _resolveDirectory();
    final dir = Directory(p.join(base.path, 'pmtiles'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<List<DownloadedMapPack>> listDownloaded() async {
    final result = <DownloadedMapPack>[];
    try {
      final regions = await getListOfRegions();
      for (final region in regions) {
        final meta = region.metadata;
        final province = (meta['province'] ?? '').toString();
        var sizeBytes = 0;
        var isComplete = false;
        try {
          final status = await getOfflineRegionStatus(region.id);
          sizeBytes = status.completedResourceSize;
          isComplete = status.isComplete;
        } catch (_) {}
        result.add(
          DownloadedMapPack(
            filename: 'region:${region.id}',
            path: region.definition.mapStyleUrl,
            sizeBytes: sizeBytes,
            modifiedAt:
                DateTime.tryParse((meta['downloadedAt'] ?? '').toString()) ??
                DateTime.now(),
            province: province.isEmpty ? 'Khu vực #${region.id}' : province,
            regionId: region.id,
            centerLat: (meta['centerLat'] as num?)?.toDouble() ??
                (region.definition.bounds.southwest.latitude +
                        region.definition.bounds.northeast.latitude) /
                    2,
            centerLon: (meta['centerLon'] as num?)?.toDouble() ??
                (region.definition.bounds.southwest.longitude +
                        region.definition.bounds.northeast.longitude) /
                    2,
            isComplete: isComplete,
          ),
        );
      }
    } catch (_) {
      // Môi trường test không có kênh native MapLibre sẽ rơi về rỗng.
    }
    try {
      final dir = await _packsDir();
      final entries = await dir.list(followLinks: false).toList();
      for (final entity in entries) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!isValidFilename(name)) continue;
        final stat = await entity.stat();
        result.add(
          DownloadedMapPack(
            filename: name,
            path: entity.path,
            sizeBytes: stat.size,
            modifiedAt: stat.modified,
            province: name,
          ),
        );
      }
    } catch (_) {}
    result.sort((a, b) => a.province.compareTo(b.province));
    return result;
  }

  static const String _defaultOfflineStyleUrl =
      'https://tiles.openfreemap.org/styles/liberty';

  Future<DownloadedMapPack> downloadRegion({
    required String province,
    required ProvinceBounds bounds,
    String? styleUrl,
    void Function(double progress)? onProgress,
  }) async {
    const customStyleUrl = String.fromEnvironment('MAP_STYLE_URL');
    final resolvedStyleUrl = (styleUrl != null &&
            (styleUrl.startsWith('https://') || styleUrl.startsWith('http://')))
        ? styleUrl
        : (customStyleUrl.isNotEmpty
            ? customStyleUrl
            : _defaultOfflineStyleUrl);
    // Đảm bảo hạn mức tile đủ cho 1 tỉnh/TP trên MapLibre Native.
    try {
      await setOfflineTileCountLimit(15000);
    } catch (_) {}
    // Xóa vùng cũ của cùng tỉnh trước khi tải lại để tránh trùng dữ liệu.
    try {
      final existing = await getListOfRegions();
      for (final r in existing) {
        if ((r.metadata['province'] ?? '').toString() == province) {
          await deleteOfflineRegion(r.id);
        }
      }
    } catch (_) {}

    final completer = Completer<void>();
    var lastProgress = 0.0;
    final region = await downloadOfflineRegion(
      OfflineRegionDefinition(
        bounds: LatLngBounds(
          southwest: LatLng(bounds.minLat, bounds.minLon),
          northeast: LatLng(bounds.maxLat, bounds.maxLon),
        ),
        mapStyleUrl: resolvedStyleUrl,
        minZoom: 6.0,
        maxZoom: 12.0,
      ),
      metadata: {
        'province': province,
        'downloadedAt': DateTime.now().toUtc().toIso8601String(),
        'centerLat': bounds.centerLat,
        'centerLon': bounds.centerLon,
      },
      onEvent: (event) {
        if (event is InProgress) {
          final normalized = (event.progress / 100.0).clamp(0.0, 1.0);
          lastProgress = normalized;
          onProgress?.call(normalized);
        } else if (event is Success) {
          onProgress?.call(1.0);
          if (!completer.isCompleted) completer.complete();
        } else if (event is Error) {
          if (!completer.isCompleted) {
            completer.completeError(
              event.cause.message ?? 'Tải gói bản đồ thất bại.',
            );
          }
        }
      },
    );

    await completer.future.timeout(
      const Duration(minutes: 4),
      onTimeout: () =>
          throw TimeoutException('Quá thời gian tải bản đồ ngoại tuyến ($lastProgress).'),
    );

    var sizeBytes = 0;
    try {
      final status = await getOfflineRegionStatus(region.id);
      sizeBytes = status.completedResourceSize;
    } catch (_) {}

    return DownloadedMapPack(
      filename: 'region:${region.id}',
      path: resolvedStyleUrl,
      sizeBytes: sizeBytes,
      modifiedAt: DateTime.now(),
      province: province,
      regionId: region.id,
      centerLat: bounds.centerLat,
      centerLon: bounds.centerLon,
      isComplete: true,
    );
  }

  Future<DownloadedMapPack> downloadPack({
    required String url,
    required String filename,
    void Function(int received, int? total)? onProgress,
  }) async {
    if (!isValidFilename(filename)) {
      throw ArgumentError.value(filename, 'filename', 'Tên tệp bản đồ không hợp lệ.');
    }
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const FormatException('Đường dẫn tải gói bản đồ không hợp lệ.');
    }

    final dir = await _packsDir();
    final targetFile = File(p.join(dir.path, filename));
    final partFile = File(p.join(dir.path, '$filename.part'));

    final request = http.Request('GET', uri);
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      throw HttpException('Máy chủ trả về mã ${response.statusCode}');
    }

    final headerBytes = <int>[];
    var received = 0;
    final total = response.contentLength;
    final sink = partFile.openWrite();
    try {
      await for (final chunk in response.stream) {
        if (headerBytes.length < 7) {
          headerBytes.addAll(chunk.take(7 - headerBytes.length));
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();

      final magic = String.fromCharCodes(headerBytes);
      if (magic != 'PMTiles') {
        if (await partFile.exists()) await partFile.delete();
        throw const FormatException('Tệp tải về không đúng định dạng PMTiles.');
      }

      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);
      final stat = await targetFile.stat();
      return DownloadedMapPack(
        filename: filename,
        path: targetFile.path,
        sizeBytes: stat.size,
        modifiedAt: stat.modified,
      );
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await partFile.exists()) await partFile.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> deletePack(String filename) async {
    if (filename.startsWith('region:')) {
      final id = int.tryParse(filename.substring('region:'.length));
      if (id != null) {
        await deleteOfflineRegion(id);
      }
      return;
    }
    if (!isValidFilename(filename)) return;
    final dir = await _packsDir();
    final file = File(p.join(dir.path, filename));
    if (await file.exists()) {
      await file.delete();
    }
  }
}

OfflinePackStore offlinePackStore = OfflinePackStore();
