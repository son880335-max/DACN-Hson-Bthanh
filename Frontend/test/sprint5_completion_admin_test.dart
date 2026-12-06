import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/data/request_draft.dart';
import 'package:flood_relief_app/core/data/vault_web.dart';
import 'package:flood_relief_app/core/theme/app_theme.dart';
import 'package:flood_relief_app/features/admin/screens/m02_admin_dashboard_screen.dart';
import 'package:flood_relief_app/features/admin/screens/m19_admin_statistics_screen.dart';
import 'package:flood_relief_app/features/admin/screens/m20_admin_settings_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c08_request_detail_waiting_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c20_profile_screen.dart';
import 'package:flood_relief_app/features/dispatch/dispatch_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<List<Map<String, dynamic>>> setupMockSession(
    String role, {
    Future<http.Response> Function(http.Request req)? handler,
  }) async {
    final original = reliefRepository;
    final calls = <Map<String, dynamic>>[];
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          Map<String, dynamic>? body;
          if (req.body.isNotEmpty) {
            try {
              body = Map<String, dynamic>.from(jsonDecode(req.body));
            } catch (_) {}
          }
          calls.add({
            'method': req.method,
            'path': req.url.path,
            'query': req.url.queryParameters,
            'body': body,
          });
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
                'reliefTypes': ['Sơ tán', 'Thực phẩm', 'Nước uống', 'Thuốc men', 'Cứu hộ'],
                'urgencyLevels': ['Khẩn cấp', 'Cao', 'Trung bình'],
                'provinces': ['Hà Nội'],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (handler != null) {
            return handler(req);
          }
          return http.Response(
            jsonEncode({'items': <Json>[], 'nextCursor': null}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+12025550101', 'pass12345', role);
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });
    return calls;
  }

  testWidgets('Rescue can 1-tap complete arrived task and switch to history (US-085, US-088)', (
    tester,
  ) async {
    const taskId = '11111111-1111-1111-1111-111111111111';
    String currentStatus = 'arrived';
    final calls = await setupMockSession(
      'rescue',
      handler: (req) async {
        if (req.url.path.endsWith('/dispatch')) {
          final mode = req.url.queryParameters['mode'];
          return http.Response(
            jsonEncode({
              'items': mode == 'history'
                  ? [
                      {
                        'id': taskId,
                        'revision': 5,
                        'status': 'completed',
                        'verification': 'valid',
                        'people': 4,
                        'types': ['Sơ tán'],
                        'urgency': 'Khẩn cấp',
                        'region': '[Đã ẩn địa chỉ chi tiết]',
                        'completedAt': '2026-12-05T12:00:00Z',
                        'peopleReached': 4,
                      },
                    ]
                  : <Json>[],
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/dispatch/$taskId')) {
          return http.Response(
            jsonEncode({
              'id': taskId,
              'revision': 4,
              'status': currentStatus,
              'verification': 'valid',
              'people': 4,
              'types': ['Sơ tán'],
              'urgency': 'Khẩn cấp',
              'data': {
                'description': 'Cần sơ tán gấp',
                'address': 'Chương Mỹ, Hà Nội',
                'landmark': 'Gần trường học',
              },
              'contact': {'name': 'Nguyễn Văn A', 'phone': '+84912345678'},
              'location': {'latitude': 20.88, 'longitude': 105.61},
              'events': <Json>[],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/dispatch/$taskId/actions')) {
          currentStatus = 'completed';
          return http.Response(
            jsonEncode({'id': taskId, 'revision': 5, 'status': 'completed'}),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'items': <Json>[]}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const DispatchDetail(
          item: {
            'id': taskId,
            'revision': 4,
            'status': 'arrived',
            'verification': 'valid',
            'people': 4,
            'types': ['Sơ tán'],
            'urgency': 'Khẩn cấp',
          },
          mode: 'assigned',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hoàn thành nhiệm vụ'), findsOneWidget);
    await tester.tap(find.text('Hoàn thành nhiệm vụ'));
    await tester.pumpAndSettle();
    expect(find.text('Hoàn thành ngay'), findsOneWidget);
    await tester.tap(find.text('Hoàn thành ngay'));
    await tester.pumpAndSettle();

    expect(
      calls.any(
        (c) =>
            c['method'] == 'POST' &&
            (c['path'] as String).endsWith('/dispatch/$taskId/actions') &&
            c['body']?['command']?['action'] == 'complete',
      ),
      isTrue,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const DispatchScreen('assigned'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lịch sử đã xong'));
    await tester.pumpAndSettle();
    expect(
      calls.any(
        (c) =>
            c['method'] == 'GET' &&
            (c['path'] as String).endsWith('/dispatch') &&
            c['query']?['mode'] == 'history',
      ),
      isTrue,
    );
  });

  testWidgets('Citizen sees outcome & submits feedback on completed request (US-087, US-090)', (
    tester,
  ) async {
    const reqId = '22222222-2222-2222-2222-222222222222';
    Json? savedFeedback;
    await setupMockSession(
      'citizen',
      handler: (req) async {
        if (req.url.path.endsWith('/requests/$reqId')) {
          return http.Response(
            jsonEncode({
              'id': reqId,
              'stage': 'completed',
              'verification': 'valid',
              'revision': 6,
              'data': {
                'types': ['Thực phẩm'],
                'people': 3,
                'urgency': 'Cao',
                'address': 'Thôn 2, Chương Mỹ',
                'landmark': 'Cổng làng',
                'latitude': 20.88,
                'longitude': 105.61,
              },
              'contact': {'name': 'Trần Thị B', 'phone': '+84912345678'},
              'receivedAt': '2026-12-05T09:00:00Z',
              'clientActionAt': '2026-12-05T09:00:00Z',
              'evidence': <Json>[],
              'completionEvidence': <Json>[],
              'outcome': {
                'teamName': 'Đội Cứu Hộ Sông Bùi',
                'completedAt': '2026-12-05T11:30:00Z',
                'peopleReached': 3,
                'deliveredItems': [
                  {'type': 'Thực phẩm', 'quantity': 3, 'unit': 'thùng'},
                ],
                'notes': 'Đã trao đủ nhu yếu phẩm.',
              },
              'feedback': savedFeedback,
              'history': <Json>[],
              'reports': <Json>[],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/requests/$reqId/feedback')) {
          savedFeedback = jsonDecode(req.body);
          return http.Response(
            jsonEncode(savedFeedback),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'items': <Json>[]}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const C08RequestDetailWaitingScreen(requestId: reqId),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kết quả cứu trợ & Bằng chứng'), findsOneWidget);
    expect(find.text('Đội Cứu Hộ Sông Bùi'), findsOneWidget);

    final btn = find.text('Xác nhận đã nhận & Phản hồi');
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Rất tận tình.');
    await tester.tap(find.text('Gửi phản hồi'));
    await tester.pumpAndSettle();

    expect(savedFeedback?['confirmedReceived'], isTrue);
    expect(savedFeedback?['comment'], 'Rất tận tình.');
  });

  testWidgets('Notification preferences save to server (US-094)', (tester) async {
    final calls = await setupMockSession(
      'citizen',
      handler: (req) async {
        if (req.url.path.endsWith('/auth/notification-preferences')) {
          return http.Response(
            jsonEncode({
              'requestUpdates': true,
              'needsInfoAlerts': true,
              'taskChanges': true,
              'floodAlerts': true,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'items': <Json>[]}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const C20ProfileScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SwitchListTile), findsNWidgets(4));
    await tester.tap(find.byType(SwitchListTile).at(1));
    await tester.pumpAndSettle();

    expect(
      calls.any(
        (c) =>
            c['method'] == 'PUT' &&
            (c['path'] as String).endsWith('/auth/notification-preferences') &&
            c['body']?['needsInfoAlerts'] == false,
      ),
      isTrue,
    );
  });

  testWidgets('Admin dashboard, statistics + CSV export, and RBAC/catalogs settings render real API data', (
    tester,
  ) async {
    await setupMockSession(
      'admin',
      handler: (req) async {
        final path = req.url.path;
        if (path.endsWith('/admin/dashboard')) {
          return http.Response(
            jsonEncode({
              'totals': {
                'totalRequests': 12,
                'waiting': 3,
                'pendingVerification': 1,
                'needsInfo': 1,
                'active': 4,
                'travelling': 2,
                'arrived': 2,
                'completed': 5,
                'approvedTeams': 6,
                'pendingTeams': 2,
              },
              'byUrgency': [
                {'urgency': 'Khẩn cấp', 'openCount': 2, 'total': 4},
              ],
              'byArea': [
                {'area': 'Hà Nội', 'openCount': 3, 'completedCount': 5, 'total': 8},
              ],
              'priorityQueue': [
                {
                  'id': '33333333-3333-3333-3333-333333333333',
                  'status': 'waiting',
                  'urgency': 'Khẩn cấp',
                  'people': 5,
                  'types': ['Sơ tán'],
                  'region': 'Chương Mỹ, Hà Nội',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/admin/statistics')) {
          return http.Response(
            jsonEncode({
              'totals': {
                'totalRequests': 12,
                'completed': 5,
                'incomplete': 7,
                'cancelled': 0,
                'invalid': 0,
                'requestedPeople': 40,
                'recordedPeopleReached': 19,
                'recordedPeopleCases': 5,
                'citizenConfirmedCount': 4,
              },
              'timings': {'avgAcceptMinutes': 12.5, 'avgCompletionMinutes': 48.0},
              'byType': [
                {'type': 'Sơ tán', 'total': 6},
              ],
              'byArea': [
                {'area': 'Hà Nội', 'completed': 5, 'pending': 3, 'total': 8},
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/admin/reports/export')) {
          return http.Response(
            '\uFEFF"Mã yêu cầu","Trạng thái"\r\n"req-1","completed"',
            200,
            headers: {'content-type': 'text/csv; charset=utf-8'},
          );
        }
        if (path.endsWith('/admin/settings/otp-limits')) {
          return http.Response(
            jsonEncode({'maxSendsPerHour': 5, 'maxSendsPerDay': 15, 'resendCooldownSeconds': 60, 'ttlMinutes': 5, 'maxVerifyAttempts': 5}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/admin/accounts')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'admin-2',
                  'displayName': 'Quản trị phụ',
                  'phone': '+84988888888',
                  'role': 'admin',
                  'locked': false,
                  'permissions': ['requests:read'],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/admin/audit')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'a1',
                  'actorName': 'Admin',
                  'action': 'report.exported',
                  'targetName': 'Admin',
                  'reason': 'CSV',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'items': <Json>[]}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      },
    );

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const M02AdminDashboardScreen()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tổng quan cứu trợ'), findsOneWidget);
    expect(find.text('19'), findsNothing);
    expect(find.text('Chương Mỹ, Hà Nội'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const M19AdminStatisticsScreen()),
    );
    await tester.pumpAndSettle();
    expect(find.text('19 người'), findsOneWidget);
    final exportBtn = find.text('Xuất báo cáo');
    await tester.ensureVisible(exportBtn);
    await tester.tap(exportBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CSV (Mở bằng Excel, chuẩn UTF-8)'));
    await tester.pumpAndSettle();
    expect(find.text('Báo cáo CSV'), findsOneWidget);
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const M20AdminSettingsScreen()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Phân quyền'), findsOneWidget);
    expect(find.text('Danh mục loại cứu trợ & mức độ khẩn cấp'), findsOneWidget);
    expect(find.text('Nhật ký thao tác quan trọng'), findsOneWidget);
  });
}

