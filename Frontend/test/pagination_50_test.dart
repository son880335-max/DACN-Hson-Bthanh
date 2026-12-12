import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/offline_pack_store.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/data/vault_web.dart';
import 'package:flood_relief_app/core/data/vietnam_regions.dart';
import 'package:flood_relief_app/core/theme/app_theme.dart';
import 'package:flood_relief_app/core/widgets/notices_dialog.dart';
import 'package:flood_relief_app/core/widgets/pagination_bar.dart';
import 'package:flood_relief_app/features/citizen/screens/c07_my_requests_screen.dart';
import 'package:flood_relief_app/features/dispatch/dispatch_screen.dart';
import 'package:flood_relief_app/features/rescue/screens/r17_offline_download_screen.dart';
import 'package:flood_relief_app/features/rescue/screens/rescue_hazards_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<void> setupMockSession(
    String role, {
    required Future<http.Response> Function(http.Request req) handler,
  }) async {
    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'test-token',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {
                  'id': 'u-$role',
                  'role': role,
                  'phone': '+12025550101',
                  'displayName': 'Tài khoản $role',
                  'teamApproved': true,
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (req.url.path.endsWith('/catalogs')) {
            return http.Response(
              jsonEncode({
                'reliefTypes': ['Sơ tán', 'Nước uống'],
                'urgencyLevels': ['Khẩn cấp', 'Cao', 'Trung bình'],
                'provinces': ['Hà Nội'],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return handler(req);
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+12025550101', 'pass12345', role);
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });
  }

  Map<String, dynamic> okJson(Map<String, dynamic> body) => body;

  http.Response jsonResponse(Map<String, dynamic> data) => http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  testWidgets('PaginationBar hides on single <=50 page and navigates multi-page', (
    tester,
  ) async {
    var page = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => PaginationBar(
              currentPage: page,
              currentCount: page == 1 ? 50 : 20,
              totalCount: 70,
              hasPrevious: page > 1,
              hasNext: page == 1,
              onPrevious: () => setState(() => page = 1),
              onNext: () => setState(() => page = 2),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Trang 1 • 1–50 / 70'), findsOneWidget);
    await tester.tap(find.text('Trang sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 2 • 51–70 / 70'), findsOneWidget);
    await tester.tap(find.text('Trang trước'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 1 • 1–50 / 70'), findsOneWidget);
  });

  testWidgets('C07MyRequestsScreen paginates 50 requests per page', (
    tester,
  ) async {
    List<Map<String, dynamic>> makeReqs(int start, int count) => List.generate(
          count,
          (i) => {
            'id': 'req-${start + i}',
            'stage': 'waiting',
            'verification': 'valid',
            'urgency': 'Cao',
            'people': 2,
            'types': ['Nước uống'],
            'address': 'Địa chỉ yêu cầu số ${start + i}',
            'createdAt': '2026-12-12T10:00:00Z',
          },
        );

    await setupMockSession(
      'citizen',
      handler: (req) async {
        if (req.url.path.endsWith('/requests')) {
          final before = req.url.queryParameters['before'];
          if (before == 'cur-50') {
            return jsonResponse({'items': makeReqs(51, 5), 'nextCursor': null});
          }
          return jsonResponse({'items': makeReqs(1, 50), 'nextCursor': 'cur-50'});
        }
        return jsonResponse({'items': <dynamic>[], 'nextCursor': null});
      },
    );

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const C07MyRequestsScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Địa chỉ yêu cầu số 1'), findsOneWidget);
    expect(find.text('Địa chỉ yêu cầu số 51'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Trang sau'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Trang sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 1 • 1–50'), findsOneWidget);

    await tester.tap(find.text('Trang sau'));
    await tester.pumpAndSettle();

    expect(find.text('Địa chỉ yêu cầu số 51'), findsOneWidget);
    expect(find.text('Địa chỉ yêu cầu số 1'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Trang 2 • 51–55'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Trang 2 • 51–55'), findsOneWidget);
  });

  testWidgets('DispatchScreen paginates 50 items per page and fetches next cursor', (
    tester,
  ) async {
    var page2Calls = 0;
    List<Map<String, dynamic>> makeTasks(int start, int count) => List.generate(
          count,
          (i) => {
            'id': 'task-${start + i}',
            'revision': 1,
            'status': 'accepted',
            'urgency': 'Cao',
            'people': 3,
            'types': ['Sơ tán'],
            'region': 'Khu vực nhiệm vụ ${start + i}',
            'isEmergency': false,
          },
        );

    await setupMockSession(
      'rescue',
      handler: (req) async {
        if (req.url.path.endsWith('/dispatch')) {
          final before = req.url.queryParameters['before'];
          if (before == 'disp-cur-50') {
            page2Calls++;
            return jsonResponse({'items': makeTasks(51, 5), 'nextCursor': null});
          }
          return jsonResponse({'items': makeTasks(1, 50), 'nextCursor': 'disp-cur-50'});
        }
        return jsonResponse({'items': <dynamic>[], 'nextCursor': null});
      },
    );

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const DispatchScreen('assigned')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Khu vực nhiệm vụ 1'), findsOneWidget);
    expect(find.text('Khu vực nhiệm vụ 51'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Trang sau'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Trang sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 1 • 1–50'), findsOneWidget);

    await tester.tap(find.text('Trang sau'));
    await tester.pumpAndSettle();

    expect(page2Calls, 1);
    expect(find.text('Khu vực nhiệm vụ 51'), findsOneWidget);
    expect(find.text('Khu vực nhiệm vụ 1'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Trang 2 • 51–55'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Trang 2 • 51–55'), findsOneWidget);

    await tester.ensureVisible(find.text('Trang trước'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trang trước'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Trang 1 • 1–50'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Trang 1 • 1–50'), findsOneWidget);
    expect(page2Calls, 1); // Uses buffered page 1 without refetch
  });

  testWidgets('R17OfflineDownloadScreen & RescueHazardsScreen paginate 50 items', (
    tester,
  ) async {
    List<Map<String, dynamic>> makeWaiting(int start, int count) => List.generate(
          count,
          (i) => {
            'id': 'wait-${start + i}',
            'revision': 1,
            'status': 'waiting',
            'urgency': 'Cao',
            'people': 2,
            'types': ['Nước uống'],
            'region': 'Điểm chờ cứu hộ ${start + i}',
          },
        );
    List<Map<String, dynamic>> makeHazards(int start, int count) => List.generate(
          count,
          (i) => {
            'id': 'haz-${start + i}',
            'kind': 'road_blocked',
            'severity': 'danger',
            'title': 'Điểm nguy hiểm ${start + i}',
            'province': 'Thành phố Hà Nội',
            'latitude': 21.02,
            'longitude': 105.84,
            'radiusMetres': 500,
            'evidenceIds': const <String>[],
            'updatedAt': '2026-12-12T10:00:00Z',
          },
        );

    await setupMockSession(
      'rescue',
      handler: (req) async {
        if (req.url.path.endsWith('/teams/me')) {
          return jsonResponse({'province': 'Thành phố Hà Nội', 'status': 'approved'});
        }
        if (req.url.path.endsWith('/dispatch')) {
          final before = req.url.queryParameters['before'];
          if (before == 'w-cur-50') {
            return jsonResponse({'items': makeWaiting(51, 5), 'nextCursor': null});
          }
          return jsonResponse({'items': makeWaiting(1, 50), 'nextCursor': 'w-cur-50'});
        }
        if (req.url.path.endsWith('/map/hazards')) {
          final before = req.url.queryParameters['before'];
          if (before == 'h-cur-50') {
            return jsonResponse(
              okJson({'items': makeHazards(51, 5), 'nextCursor': null, 'total': 55}),
            );
          }
          return jsonResponse(
            okJson({'items': makeHazards(1, 50), 'nextCursor': 'h-cur-50', 'total': 55}),
          );
        }
        if (req.url.path.endsWith('/map/overview')) {
          return jsonResponse({'heatPoints': <dynamic>[], 'hazards': <dynamic>[]});
        }
        return jsonResponse({'items': <dynamic>[], 'nextCursor': null});
      },
    );

    final originalPackStore = offlinePackStore;
    offlinePackStore = _FakeOfflinePackStore();
    addTearDown(() => offlinePackStore = originalPackStore);

    // 1. R17
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const R17OfflineDownloadScreen()),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Điểm chờ cứu hộ 1'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Điểm chờ cứu hộ 1'), findsOneWidget);
    expect(find.text('Điểm chờ cứu hộ 51'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Trang sau'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Trang sau'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trang sau'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Điểm chờ cứu hộ 51'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Điểm chờ cứu hộ 51'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Trang 2 • 51–55'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Trang 2 • 51–55'), findsOneWidget);

    // 2. RescueHazardsScreen
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const RescueHazardsScreen(province: 'Thành phố Hà Nội'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Điểm nguy hiểm 1'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Điểm nguy hiểm 1'), findsOneWidget);
    expect(find.text('Điểm nguy hiểm 51'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Trang sau'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Trang sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 1 • 1–50 / 55'), findsOneWidget);

    await tester.tap(find.text('Trang sau'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Điểm nguy hiểm 51'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Điểm nguy hiểm 51'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Trang 2 • 51–55 / 55'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Trang 2 • 51–55 / 55'), findsOneWidget);
  });

  testWidgets('NoticesDialog paginates 50 notices per page', (tester) async {
    List<Map<String, dynamic>> makeNotices(int start, int count) => List.generate(
          count,
          (i) => {
            'id': '${1000 - start - i}',
            'requestId': 'req-1',
            'kind': 'review',
            'category': 'requestUpdates',
            'message': 'Thông báo số ${start + i}',
            'createdAt': '2026-12-12T08:00:00Z',
            'read': false,
          },
        );

    await setupMockSession(
      'citizen',
      handler: (req) async {
        if (req.url.path.endsWith('/notices')) {
          final before = req.url.queryParameters['before'];
          if (before == 'not-50') {
            return jsonResponse({'items': makeNotices(51, 5), 'nextCursor': null});
          }
          return jsonResponse({'items': makeNotices(1, 50), 'nextCursor': 'not-50'});
        }
        return jsonResponse({'items': <dynamic>[], 'nextCursor': null});
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showNotices(context),
              child: const Text('Mở thông báo'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Mở thông báo'));
    await tester.pumpAndSettle();

    expect(find.text('Thông báo số 1'), findsOneWidget);
    expect(find.text('Thông báo số 51'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Trang sau'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Trang sau'));
    await tester.pumpAndSettle();
    expect(find.text('Trang 1 • 1–50'), findsOneWidget);

    await tester.tap(find.text('Trang sau'));
    await tester.pumpAndSettle();

    expect(find.text('Thông báo số 51'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Trang 2 • 51–55'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Trang 2 • 51–55'), findsOneWidget);
  });
}

class _FakeOfflinePackStore implements OfflinePackStore {
  @override
  Future<List<DownloadedMapPack>> listDownloaded() async => const [];

  @override
  Future<DownloadedMapPack> downloadPack({
    required String url,
    required String filename,
    void Function(int received, int? total)? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<DownloadedMapPack> downloadRegion({
    required String province,
    required ProvinceBounds bounds,
    String? styleUrl,
    void Function(double progress)? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> deletePack(String filename) async {}
}
