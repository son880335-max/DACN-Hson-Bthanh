import 'dart:convert';

import 'package:http/http.dart' as http;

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

  Future<List<PlaceSuggestion>> search(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.length < 2) return const [];

    final uri = Uri.parse(_baseUrl).replace(
      queryParameters: {
        'q': query,
        'format': 'jsonv2',
        'countrycodes': 'vn',
        'accept-language': 'vi',
        'limit': '5',
      },
    );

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

    if (response.statusCode != 200) {
      throw 'Không thể tìm địa điểm lúc này (mã ${response.statusCode}).';
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) return const [];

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
    return results;
  }
}

PlaceSearchService placeSearchService = PlaceSearchService();

