import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
import 'package:flood_relief_app/features/citizen/screens/c10_track_rescue_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c13_flood_map_screen.dart';
import 'package:flood_relief_app/features/rescue/screens/r13_rescue_navigation_route_screen.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('vietnam_sovereignty.geojson includes Hoang Sa, Truong Sa and Bien Dong islands', () {
    final file = File('assets/geojson/vietnam_sovereignty.geojson');
    expect(file.existsSync(), isTrue);
    final raw = file.readAsStringSync();
    expect(raw, contains('Quần đảo Hoàng Sa\\n(TP. Đà Nẵng, Việt Nam)'));
    expect(raw, contains('Quần đảo Trường Sa\\n(Tỉnh Khánh Hòa, Việt Nam)'));
    expect(raw, contains('Biển Đông'));
    expect(raw, contains('Đảo Trường Sa'));
    expect(raw, contains('Đảo Phú Lâm'));
    expect(raw, isNot(contains('"kind": "archipelago"')));
  });

  testWidgets('C13FloodMapScreen hides request filters and other requests from Citizen role', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/map/overview')) {
          return http.Response(
            jsonEncode({
              'heatPoints': [],
              'myRequest': {
                'id': 'req-own',
                'latitude': 16.05,
                'longitude': 108.20,
                'stage': 'waiting',
                'urgency': 'Cao',
              },
              'hazards': [],
              'generatedAt': '2026-12-06T00:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi)
      ..account = {'id': 'cit-1', 'role': 'citizen', 'displayName': 'Người dân'};

    await tester.pumpWidget(const MaterialApp(home: C13FloodMapScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Mọi mức độ'), findsNothing);
    expect(find.text('Mọi nhu cầu'), findsNothing);
    expect(find.text('Mọi mức ngập'), findsOneWidget);
  });

  testWidgets('C13FloodMapScreen renders overview, filters by severity and lets admin deactivate hazard', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    bool deactivated = false;
    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/map/overview')) {
          return http.Response(
            jsonEncode({
              'heatPoints': [
                {'latitude': 16.05, 'longitude': 108.20, 'requestCount': 3, 'peopleCount': 9, 'urgency': 'Khẩn cấp'},
              ],
              'hazards': deactivated
                  ? []
                  : [
                      {
                        'id': 'h-1',
                        'kind': 'flood_zone',
                        'severity': 'danger',
                        'title': 'Ngã ba Hòa Vang ngập sâu',
                        'description': 'Nước ngập 1.4m',
                        'latitude': 16.01,
                        'longitude': 108.15,
                        'radiusMetres': 600,
                        'updatedAt': '2026-12-05T10:00:00Z',
                      },
                    ],
              'generatedAt': '2026-12-05T10:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'DELETE' && req.url.path.endsWith('/map/hazards/h-1')) {
          deactivated = true;
          return http.Response(jsonEncode({'id': 'h-1', 'active': false}), 200);
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi)
      ..account = {'id': 'admin-1', 'role': 'admin', 'displayName': 'Admin'};

    await tester.pumpWidget(const MaterialApp(home: C13FloodMapScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('vietnam-map-test-canvas')), findsOneWidget);
    expect(find.textContaining('Ngã ba Hòa Vang ngập sâu'), findsOneWidget);

    await tester.tap(find.byTooltip('Gỡ vùng ngập hết hiệu lực'));
    await tester.pumpAndSettle();

    expect(deactivated, isTrue);
    expect(find.textContaining('Hiện chưa có cảnh báo ngập đang hiệu lực.'), findsOneWidget);
  });

  testWidgets('R13RescueNavigationRouteScreen shows flood warning dialog before external Google Maps', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/dispatch/t-1')) {
          return http.Response(
            jsonEncode({
              'id': 't-1',
              'status': 'travelling',
              'data': {'address': 'Xã Tân Tiến, Chương Mỹ'},
              'location': {'latitude': 20.892, 'longitude': 105.619},
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/map/overview')) {
          return http.Response(
            jsonEncode({
              'heatPoints': [],
              'hazards': [
                {
                  'id': 'hz-1',
                  'kind': 'road_blocked',
                  'severity': 'danger',
                  'title': 'Cầu Tân Tiến bị ngập',
                  'latitude': 20.89,
                  'longitude': 105.62,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(
      const MaterialApp(home: R13RescueNavigationRouteScreen(taskId: 't-1')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('20.89200, 105.61900'), findsOneWidget);
    final navBtn = find.widgetWithText(AppButton, 'Mở chỉ đường Google Maps');
    await tester.ensureVisible(navBtn);
    await tester.tap(navBtn);
    await tester.pumpAndSettle();

    expect(find.text('Mở dẫn đường Google Maps'), findsOneWidget);
    expect(find.textContaining('Google Maps không phản ánh các đoạn đường ngập sâu'), findsOneWidget);
    await tester.tap(find.text('Quay lại'));
    await tester.pumpAndSettle();
  });

  testWidgets('C10TrackRescueScreen displays assigned rescue team and Vietnam map', (tester) async {
    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/dispatch/req-9')) {
          return http.Response(
            jsonEncode({
              'id': 'req-9',
              'status': 'travelling',
              'teamName': 'Đội Xuồng Máy 02',
              'location': {'latitude': 16.463, 'longitude': 107.595},
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(
      const MaterialApp(home: C10TrackRescueScreen(requestId: 'req-9')),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Đội Xuồng Máy 02'), findsOneWidget);
    expect(find.byKey(const ValueKey('vietnam-map-test-canvas')), findsOneWidget);
  });
}
