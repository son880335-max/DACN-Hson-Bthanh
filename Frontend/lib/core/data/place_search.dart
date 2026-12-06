import 'dart:convert';

import 'package:http/http.dart' as http;

import 'vietnam_regions.dart';

class PlaceSuggestion {
  const PlaceSuggestion({
    required this.displayName,
    required this.latitude,
    required this.longitude,
  });

  final String displayName;
  final double latitude;
  final double longitude;
}

class PlaceSearchService {
  PlaceSearchService({
    http.Client? client,
    String? baseUrl,
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl ?? 'https://nominatim.openstreetmap.org/search';

  final http.Client _client;
  final String _baseUrl;

  static String _fold(String s) {
    const from =
        'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
        'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
    const to =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
        'AAAAAAAAAAAAAAAAAEEEEEEEEEEEIIIIIOOOOOOOOOOOOOOOOOUUUUUUUUUUUYYYYYD';
    var out = s.trim();
    for (var i = 0; i < from.length; i++) {
      out = out.replaceAll(from[i], to[i]);
    }
    return out.toLowerCase();
  }

  List<PlaceSuggestion> _searchLocalRegions(String rawQuery) {
    final q = _fold(rawQuery);
    if (q.length < 2) return const [];
    final matches = <PlaceSuggestion>[];
    for (final entry in vietnamProvinceBounds.entries) {
      final nameFold = _fold(entry.key);
      final shortNameFold = nameFold
          .replaceFirst('thanh pho ', '')
          .replaceFirst('tinh ', '');
      if (nameFold.contains(q) ||
          shortNameFold.contains(q) ||
          (q == 'hcm' && nameFold.contains('ho chi minh')) ||
          (q == 'tphcm' && nameFold.contains('ho chi minh'))) {
        matches.add(
          PlaceSuggestion(
            displayName: entry.key,
            latitude: entry.value.centerLat,
            longitude: entry.value.centerLon,
          ),
        );
      }
      if (matches.length >= 5) break;
    }
    return matches;
  }

  Future<List<PlaceSuggestion>> search(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.length < 2) return const [];

    final uri = Uri.parse(_baseUrl).replace(
      queryParameters: {
        'q': query,
        'format': 'jsonv2',
        'countrycodes': 'vn',
        'accept-language': 'vi',
        'limit': '6',
      },
    );

    try {
      final response = await _client
          .get(
            uri,
            headers: const {
              'User-Agent':
                  'FloodReliefAppVN/1.0 (Vietnam Flood Relief; contact: son880335@gmail.com)',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List) {
          final results = <PlaceSuggestion>[];
          for (final item in decoded) {
            if (item is! Map) continue;
            final lat = double.tryParse((item['lat'] ?? '').toString());
            final lon = double.tryParse((item['lon'] ?? '').toString());
            final name = (item['display_name'] ?? '').toString().trim();
            if (lat == null ||
                lon == null ||
                !lat.isFinite ||
                !lon.isFinite ||
                lat.abs() > 90 ||
                lon.abs() > 180 ||
                name.isEmpty) {
              continue;
            }
            results.add(
              PlaceSuggestion(
                displayName: name,
                latitude: lat,
                longitude: lon,
              ),
            );
          }
          if (results.isNotEmpty) return results;
        }
      }
      final fallback = _searchLocalRegions(query);
      if (fallback.isNotEmpty) return fallback;
      if (response.statusCode != 200) {
        throw 'Không thể tìm địa điểm lúc này (mã ${response.statusCode}).';
      }
      return const [];
    } catch (e) {
      final fallback = _searchLocalRegions(query);
      if (fallback.isNotEmpty) return fallback;
      if (e is String) rethrow;
      throw 'Không tìm được địa điểm. Hãy kiểm tra mạng hoặc chạm trực tiếp lên bản đồ.';
    }
  }
}

PlaceSearchService placeSearchService = PlaceSearchService();

