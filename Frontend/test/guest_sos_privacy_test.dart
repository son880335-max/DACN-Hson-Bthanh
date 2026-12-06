import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/data/request_draft.dart';
import 'package:flood_relief_app/core/data/vault.dart';
import 'package:flood_relief_app/core/data/vault_web.dart' show MemoryVault;
import 'package:flood_relief_app/core/theme/app_theme.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
import 'package:flood_relief_app/features/admin/screens/m02_admin_dashboard_screen.dart';
import 'package:flood_relief_app/features/admin/screens/m19_admin_statistics_screen.dart';
import 'package:flood_relief_app/features/auth/screens/a01_role_selection_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c02_emergency_sos_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c06_request_wizard_step4_review_submit_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c07_my_requests_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c20_profile_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c21_data_privacy_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/citizen_shell_screen.dart';
import 'package:flood_relief_app/features/dispatch/dispatch_screen.dart';
import 'package:flood_relief_app/features/rescue/screens/r17_offline_download_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('Guest mode blocks identity actions, shows clean C07 state, calls public map (0 PII), and has no guest for Rescue/Admin', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final calls = <String>[];
    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          calls.add('${req.method} ${req.url.path}');
          if (req.url.path.endsWith('/public/map/overview')) {
            return http.Response(
              jsonEncode({
                'heatPoints': [],
                'myRequest': null,
                'hazards': [
                  {
                    'id': 'hz-pub-1',
                    'kind': 'flood_zone',
                    'severity': 'danger',
                    'title': 'Ngập sâu Quốc lộ 1A',
                    'description': 'Nước ngập 1.2m',
                    'latitude': 16.05,
                    'longitude': 108.20,
                    'radiusMetres': 500,
                    'updatedAt': '2026-12-06T00:00:00Z',
                  },
                ],
                'generatedAt': '2026-12-06T00:00:00Z',
              }),
              200,
              headers: jsonHeaders,
            );
          }
          return http.Response(jsonEncode({'code': 'UNAUTHORIZED'}), 401, headers: jsonHeaders);
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });

    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const CitizenShellScreen()));
    await tester.pumpAndSettle();

    expect(calls, isEmpty);
    expect(find.textContaining('112'), findsWidgets);

    // 1. Tap SOS -> blocked by ensureCitizenSignedIn dialog -> dismiss
    await tester.tap(find.widgetWithText(AppButton, 'Báo cáo khẩn cấp (SOS)'));
    await tester.pumpAndSettle();
    expect(find.text('Cần đăng nhập tài khoản'), findsOneWidget);
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();

    // 2. Tap Normal Request -> blocked by ensureCitizenSignedIn dialog
    final normalBtn = find.widgetWithText(AppButton, 'Gửi yêu cầu hỗ trợ (thường)');
    await tester.ensureVisible(normalBtn);
    await tester.tap(normalBtn);
    await tester.pumpAndSettle();
    expect(find.text('Cần đăng nhập tài khoản'), findsOneWidget);
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();

    // 3. Tap Notification bell -> blocked by ensureCitizenSignedIn dialog
    await tester.tap(find.byTooltip('Thông báo yêu cầu'));
    await tester.pumpAndSettle();
    expect(find.text('Cần đăng nhập tài khoản'), findsOneWidget);
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();

    // 4. Tap "Yêu cầu" bottom tab -> blocked by ensureCitizenSignedIn dialog, stays on tab 0
    await tester.tap(find.text('Yêu cầu'));
    await tester.pumpAndSettle();
    expect(find.text('Cần đăng nhập tài khoản'), findsOneWidget);
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
    expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 0);
    expect(calls, isEmpty);

    // 5. Switch to Bản đồ tab -> calls /public/map/overview (not /map/overview) & renders sovereignty layer
    await tester.tap(find.text('Bản đồ'));
    await tester.pumpAndSettle();
    expect(calls, ['GET /api/v1/public/map/overview']);
    expect(find.byKey(const ValueKey('vietnam-map-test-canvas')), findsOneWidget);
    expect(find.textContaining('Ngập sâu Quốc lộ 1A'), findsOneWidget);

    // 6. C07MyRequestsScreen standalone when !signedIn shows clean login state without API calls
    final callsBeforeC07 = calls.length;
    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const C07MyRequestsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Đăng nhập để theo dõi yêu cầu'), findsOneWidget);
    expect(calls.length, callsBeforeC07);

    // 7. C20ProfileScreen when !signedIn shows Guest banner and Rescue/Admin portal (no guest for Rescue/Admin)
    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const C20ProfileScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Chế độ Khách (Người dân)'), findsOneWidget);
    final portalBtn = find.text('Cổng Đội cứu hộ / Quản trị viên');
    await tester.ensureVisible(portalBtn);
    await tester.tap(portalBtn);
    await tester.pumpAndSettle();

    expect(find.byType(A01RoleSelectionScreen), findsOneWidget);
    expect(find.text('Đội cứu hộ'), findsOneWidget);
    expect(find.text('Dành cho quản trị viên'), findsOneWidget);
    expect(find.textContaining('Chế độ khách cho Đội cứu hộ'), findsNothing);
  });

  testWidgets('C02EmergencySosScreen submits isEmergency=true & legalBasis=vital_interest in 1 tap', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final postedRequests = <Map<String, dynamic>>[];

    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'cit-tok',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {'id': 'cit-sos', 'role': 'citizen', 'phone': '+84912000111', 'displayName': 'Người Dân SOS'},
              }),
              201,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'POST' && req.url.path.endsWith('/auth/consent')) {
            return http.Response(jsonEncode({'consented': true}), 201, headers: jsonHeaders);
          }
          if (req.method == 'GET' && req.url.path.endsWith('/requests/sos-req-1')) {
            return http.Response(
              jsonEncode({
                'id': 'sos-req-1',
                'stage': 'waiting',
                'revision': 1,
                'verification': 'pending',
                'isEmergency': true,
                'legalBasis': 'vital_interest',
                'data': {
                  'types': ['Cứu hộ', 'Sơ tán'],
                  'people': 1,
                  'urgency': 'Khẩn cấp',
                  'description': 'Báo cáo khẩn cấp SOS cần cứu hộ ngay.',
                  'address': 'Vị trí GPS (16.05440, 108.20220)',
                  'landmark': '',
                  'latitude': 16.0544,
                  'longitude': 108.2022,
                },
                'contact': {'name': 'Người Dân SOS', 'phone': '+84912000111'},
                'receivedAt': '2026-12-06T00:00:00Z',
                'clientActionAt': '2026-12-06T00:00:00Z',
                'evidence': [],
                'history': [],
                'reports': [],
              }),
              200,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'POST' && req.url.path.endsWith('/requests')) {
            final decoded = Map<String, dynamic>.from(jsonDecode(req.body));
            postedRequests.add(decoded);
            return http.Response(
              jsonEncode({
                'requestId': 'sos-req-1',
                'revision': 1,
                'stage': 'waiting',
                'verification': 'pending',
                'isEmergency': true,
                'legalBasis': 'vital_interest',
                'serverSavedAt': '2026-12-06T00:00:00Z',
                'receivedAt': '2026-12-06T00:00:00Z',
              }),
              201,
              headers: jsonHeaders,
            );
          }
          return http.Response(jsonEncode({'items': <Json>[]}), 200, headers: jsonHeaders);
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+84912000111', 'pass', 'citizen');
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const C02EmergencySosScreen(
          initialLatitude: 16.0544,
          initialLongitude: 108.2022,
          initialLocationSource: 'gps',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('112'), findsWidgets);
    expect(find.textContaining('114'), findsWidgets);

    final sosBtn = find.widgetWithText(AppButton, 'GỬI BÁO CÁO KHẨN CẤP (SOS)');
    await tester.ensureVisible(sosBtn);
    await tester.tap(sosBtn);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(postedRequests.length, 1);
    final sosData = postedRequests.single['data'] as Map<String, dynamic>;
    expect(sosData['isEmergency'], isTrue);
    expect(sosData['legalBasis'], 'vital_interest');
    expect(sosData['urgency'], 'Khẩn cấp');

    // Close receipt dialog
    await tester.tap(find.text('Theo dõi cứu hộ'));
    await tester.pumpAndSettle();
  });

  testWidgets('C06 does not swallow POST /auth/consent error and does not submit request', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final postedRequests = <Map<String, dynamic>>[];
    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'cit-tok',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {'id': 'cit-c06', 'role': 'citizen', 'phone': '+84912000111', 'displayName': 'Người Dân'},
              }),
              201,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'POST' && req.url.path.endsWith('/auth/consent')) {
            return http.Response(jsonEncode({'code': 'SERVER_ERROR', 'message': 'Lỗi máy chủ đồng ý dữ liệu.'}), 500, headers: jsonHeaders);
          }
          if (req.method == 'POST' && req.url.path.endsWith('/requests')) {
            postedRequests.add(Map<String, dynamic>.from(jsonDecode(req.body)));
          }
          return http.Response(jsonEncode({'items': <Json>[]}), 200, headers: jsonHeaders);
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+84912000111', 'pass', 'citizen');
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });

    final draft = RequestDraft(
      values: {
        ...RequestDraft().values,
        'types': ['Nước uống'],
        'description': 'Cần nước',
        'address': 'Xã Tân Tiến',
        'latitude': 20.88,
        'longitude': 105.62,
        'locationSource': 'pin',
        'locationConfirmedAt': '2026-12-06T00:00:00Z',
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: C06RequestWizardStep4ReviewSubmitScreen(
          reliefTypes: const ['Nước uống'],
          totalPeople: 1,
          urgency: 'Cao',
          address: 'Xã Tân Tiến',
          landmark: '',
          photosCount: 0,
          photoNote: 'Cần nước',
          draft: draft,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final checkbox = find.byType(Checkbox);
    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    final submitBtn = find.widgetWithText(AppButton, 'Gửi yêu cầu cứu trợ');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(postedRequests, isEmpty, reason: 'POST /requests must NOT be called when /auth/consent fails');
    expect(find.text('Lỗi máy chủ đồng ý dữ liệu.'), findsOneWidget);
  });

  testWidgets('DispatchScreen, M02AdminDashboardScreen show SOS KHẨN CẤP badge and M19 exports emergencyOnly=1', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final exportQueries = <Map<String, String>>[];
    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'adm-tok',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {'id': 'adm-1', 'role': 'admin', 'phone': '+84912000222', 'displayName': 'Admin'},
              }),
              201,
              headers: jsonHeaders,
            );
          }
          if (req.url.path.endsWith('/dispatch')) {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'req-sos-disp',
                    'revision': 1,
                    'status': 'waiting',
                    'verification': 'valid',
                    'urgency': 'Khẩn cấp',
                    'isEmergency': true,
                    'legalBasis': 'vital_interest',
                    'people': 4,
                    'types': ['Cứu hộ', 'Sơ tán'],
                  },
                ],
                'nextCursor': null,
              }),
              200,
              headers: jsonHeaders,
            );
          }
          if (req.url.path.endsWith('/admin/dashboard')) {
            return http.Response(
              jsonEncode({
                'totals': {
                  'totalRequests': 1,
                  'waiting': 1,
                  'pendingVerification': 0,
                  'needsInfo': 0,
                  'active': 0,
                  'travelling': 0,
                  'arrived': 0,
                  'completed': 0,
                  'approvedTeams': 1,
                  'pendingTeams': 0,
                },
                'byUrgency': [],
                'byArea': [],
                'priorityQueue': [
                  {
                    'id': 'req-sos-dash',
                    'status': 'waiting',
                    'urgency': 'Khẩn cấp',
                    'isEmergency': true,
                    'legalBasis': 'vital_interest',
                    'people': 4,
                    'types': ['Cứu hộ'],
                    'region': 'Chương Mỹ, Hà Nội',
                  },
                ],
              }),
              200,
              headers: jsonHeaders,
            );
          }
          if (req.url.path.endsWith('/admin/statistics')) {
            return http.Response(
              jsonEncode({
                'totals': {
                  'totalRequests': 1,
                  'completed': 0,
                  'incomplete': 1,
                  'cancelled': 0,
                  'invalid': 0,
                  'requestedPeople': 4,
                  'recordedPeopleReached': 0,
                  'recordedPeopleCases': 0,
                  'citizenConfirmedCount': 0,
                },
                'timings': {'avgAcceptMinutes': null, 'avgCompletionMinutes': null},
                'byType': [],
                'byArea': [],
              }),
              200,
              headers: jsonHeaders,
            );
          }
          if (req.url.path.endsWith('/admin/reports/export')) {
            exportQueries.add(Map<String, String>.from(req.url.queryParameters));
            return http.Response('"Mã yêu cầu"\r\n"req-sos-dash"', 200, headers: {'content-type': 'text/csv; charset=utf-8'});
          }
          return http.Response(jsonEncode({'items': <Json>[]}), 200, headers: jsonHeaders);
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+84912000222', 'pass', 'admin');
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });

    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const DispatchScreen('admin')));
    await tester.pumpAndSettle();
    expect(find.text('SOS KHẨN CẤP'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const M02AdminDashboardScreen()));
    await tester.pumpAndSettle();
    expect(find.text('SOS KHẨN CẤP'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const M19AdminStatisticsScreen()));
    await tester.pumpAndSettle();
    final sosExportBtn = find.text('Xuất riêng báo cáo Khẩn cấp (SOS)');
    await tester.ensureVisible(sosExportBtn);
    await tester.tap(sosExportBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CSV (Mở bằng Excel, chuẩn UTF-8)'));
    await tester.pumpAndSettle();

    expect(exportQueries.length, 1);
    expect(exportQueries.single['emergencyOnly'], '1');
    expect(find.text('Báo cáo SOS Khẩn cấp (CSV)'), findsOneWidget);
  });

  test('Offline rescue filters completed/cancelled and wipes PII on complete in encrypted SQLite vault', () async {
    final tmpDbDir = await Directory.systemTemp.createTemp('vault_offline_complete_');
    databaseFactoryFfi.setDatabasesPath(tmpDbDir.path);
    final original = reliefRepository;
    addTearDown(() async {
      await reliefRepository.logout();
      reliefRepository.dispose();
      reliefRepository = original;
      if (await tmpDbDir.exists()) await tmpDbDir.delete(recursive: true);
    });

    const rescueId = '00000000-0000-4000-8000-000000000088';
    const openId = '11111111-1111-4000-8000-000000000011';
    const doneId = '22222222-2222-4000-8000-000000000022';
    const cancelId = '33333333-3333-4000-8000-000000000033';

    var online = true;
    final sentActions = <String>[];

    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'tok-res',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {'id': rescueId, 'role': 'rescue', 'displayName': 'Đội 88', 'phone': '+84919000888', 'teamApproved': true},
              }),
              201,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'DELETE' && req.url.path.endsWith('/auth/session')) {
            return http.Response('{}', 200, headers: jsonHeaders);
          }
          if (req.method == 'GET' && req.url.path.endsWith('/dispatch/offline-bundle')) {
            return http.Response(
              jsonEncode({
                'generatedAt': DateTime.now().toUtc().toIso8601String(),
                'piiExpiresHours': 24,
                'tasks': [
                  {
                    'id': openId,
                    'revision': 2,
                    'status': 'accepted',
                    'stage': 'accepted',
                    'verification': 'valid',
                    'isEmergency': true,
                    'legalBasis': 'vital_interest',
                    'people': 5,
                    'urgency': 'Khẩn cấp',
                    'types': ['Cứu hộ', 'Sơ tán'],
                    'data': {
                      'description': 'Nước ngập tới mái nhà',
                      'address': 'Xóm Bãi, Tân Tiến',
                      'landmark': 'Cạnh nhà văn hóa thôn',
                    },
                    'contact': {'name': 'Bà Lan', 'phone': '+84912345888'},
                    'location': {'latitude': 20.88, 'longitude': 105.62},
                    'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
                  },
                  {
                    'id': doneId,
                    'revision': 5,
                    'status': 'completed',
                    'stage': 'completed',
                    'verification': 'valid',
                    'people': 2,
                    'urgency': 'Cao',
                    'types': ['Thực phẩm'],
                    'data': {'address': 'Đã xong'},
                    'contact': {'name': 'Xong Rồi', 'phone': '+84912000001'},
                    'location': {'latitude': 20.89, 'longitude': 105.63},
                    'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
                  },
                  {
                    'id': cancelId,
                    'revision': 3,
                    'status': 'cancelled',
                    'stage': 'cancelled',
                    'verification': 'valid',
                    'people': 1,
                    'urgency': 'Trung bình',
                    'types': ['Nước uống'],
                    'data': {'address': 'Đã hủy'},
                    'contact': {'name': 'Hủy Rồi', 'phone': '+84912000002'},
                    'location': {'latitude': 20.90, 'longitude': 105.64},
                    'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
                  },
                ],
                'hazards': [],
              }),
              200,
              headers: jsonHeaders,
            );
          }
          if (!online) throw http.ClientException('Offline');
          if (req.method == 'POST' && req.url.path.contains('/dispatch/') && req.url.path.endsWith('/actions')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final action = body['command']?['action']?.toString() ?? '';
            final progress = body['command']?['progress']?.toString();
            sentActions.add(progress ?? action);
            return http.Response(
              jsonEncode({'id': openId, 'revision': (body['revision'] as int) + 1, 'status': progress ?? 'completed'}),
              201,
              headers: jsonHeaders,
            );
          }
          return http.Response(jsonEncode({'items': <Json>[]}), 200, headers: jsonHeaders);
        }),
      ),
      openStore: openVault,
    );

    await reliefRepository.login('+84919000888', 'pass', 'rescue');
    await reliefRepository.downloadRescueOfflineBundle();

    // Only open task is kept (completed & cancelled are filtered out)
    expect(reliefRepository.rescueOfflineTasks.map((t) => t['id']).toList(), [openId]);

    // Queue travelling -> arrived -> complete offline -> immediately wiped from rescueOfflineTasks & vault
    online = false;
    await reliefRepository.queueRescueAction(openId, 2, {'action': 'progress', 'progress': 'travelling'});
    expect(reliefRepository.rescueOfflineTasks.first['status'], 'travelling');
    await reliefRepository.queueRescueAction(openId, 3, {'action': 'progress', 'progress': 'arrived'});
    await reliefRepository.queueRescueAction(openId, 4, {'action': 'complete'});
    expect(reliefRepository.rescueOfflineTasks, isEmpty);

    final vault = await openVault(rescueId);
    final rawBundle = await vault.read('rescue_bundle');
    expect(rawBundle, isNotNull);
    final decodedBundle = jsonDecode(utf8.decode(rawBundle!)) as Map<String, dynamic>;
    expect(decodedBundle['tasks'], isEmpty);

    // Online again -> flushRescueOutbox sends actions and STILL keeps completed task deleted from rescue_bundle
    online = true;
    await reliefRepository.flushRescueOutbox();
    expect(sentActions, ['travelling', 'arrived', 'complete']);
    expect(reliefRepository.rescueOfflineTasks, isEmpty);
    await vault.close();
  });

  testWidgets('R17OfflineDownloadScreen opens DispatchDetail offline with full citizen info', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const openId = '11111111-1111-4000-8000-000000000011';
    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'tok-res',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {'id': 'r-mem', 'role': 'rescue', 'displayName': 'Đội 88', 'phone': '+84919000888', 'teamApproved': true},
              }),
              201,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'GET' && req.url.path.endsWith('/dispatch/offline-bundle')) {
            return http.Response(
              jsonEncode({
                'generatedAt': DateTime.now().toUtc().toIso8601String(),
                'piiExpiresHours': 24,
                'tasks': [
                  {
                    'id': openId,
                    'revision': 2,
                    'status': 'accepted',
                    'stage': 'accepted',
                    'verification': 'valid',
                    'isEmergency': true,
                    'legalBasis': 'vital_interest',
                    'people': 5,
                    'urgency': 'Khẩn cấp',
                    'types': ['Cứu hộ', 'Sơ tán'],
                    'data': {
                      'description': 'Nước ngập tới mái nhà',
                      'address': 'Xóm Bãi, Tân Tiến',
                      'landmark': 'Cạnh nhà văn hóa thôn',
                    },
                    'contact': {'name': 'Bà Lan', 'phone': '+84912345888'},
                    'location': {'latitude': 20.88, 'longitude': 105.62},
                    'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
                  },
                ],
                'hazards': [],
              }),
              200,
              headers: jsonHeaders,
            );
          }
          throw http.ClientException('Offline');
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+84919000888', 'pass', 'rescue');
    await reliefRepository.downloadRescueOfflineBundle();
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });

    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const R17OfflineDownloadScreen()));
    await tester.pumpAndSettle();

    expect(find.text('SOS KHẨN CẤP'), findsOneWidget);
    expect(find.textContaining('Bà Lan'), findsOneWidget);

    final detailBtn = find.text('Xem chi tiết');
    await tester.ensureVisible(detailBtn);
    await tester.tap(detailBtn);
    await tester.pumpAndSettle();

    expect(find.byType(DispatchDetail), findsOneWidget);
    expect(find.textContaining('Nước ngập tới mái nhà'), findsOneWidget);
    expect(find.textContaining('Cạnh nhà văn hóa thôn'), findsOneWidget);
    expect(find.textContaining('+84912345888'), findsOneWidget);
  });

  testWidgets('PDPL 2025 rights on C20 & C21: export my-data, withdraw consent, and delete account', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final calls = <String>[];
    String? deleteBody;
    final original = reliefRepository;
    reliefRepository = ReliefRepository(
      api: ApiClient(
        client: MockClient((req) async {
          calls.add('${req.method} ${req.url.path}');
          if (req.url.path.endsWith('/auth/login')) {
            return http.Response(
              jsonEncode({
                'token': 'pdpl-tok',
                'expiresAt': '2099-01-01T00:00:00Z',
                'account': {'id': 'cit-pdpl', 'role': 'citizen', 'phone': '+84912000333', 'displayName': 'Chủ Thể Dữ Liệu'},
              }),
              201,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'GET' && req.url.path.endsWith('/auth/my-data')) {
            return http.Response(
              jsonEncode({
                'exportedAt': '2026-12-06T00:00:00Z',
                'account': {'id': 'cit-pdpl', 'displayName': 'Chủ Thể Dữ Liệu'},
                'requests': [],
                'team': null,
                'recentAccessAudits': [],
              }),
              200,
              headers: jsonHeaders,
            );
          }
          if (req.method == 'DELETE' && req.url.path.endsWith('/auth/consent')) {
            return http.Response(jsonEncode({'withdrawn': true, 'withdrawnAt': '2026-12-06T00:00:00Z'}), 200, headers: jsonHeaders);
          }
          if (req.method == 'DELETE' && req.url.path.endsWith('/auth/account')) {
            deleteBody = req.body;
            return http.Response(jsonEncode({'deleted': true}), 200, headers: jsonHeaders);
          }
          return http.Response(jsonEncode({'items': <Json>[]}), 200, headers: jsonHeaders);
        }),
      ),
      openStore: (_) async => MemoryVault(),
    );
    await reliefRepository.login('+84912000333', 'Secret123!', 'citizen');
    addTearDown(() {
      reliefRepository.dispose();
      reliefRepository = original;
    });

    await tester.pumpWidget(MaterialApp(theme: AppTheme.lightTheme, home: const C21DataPrivacyScreen()));
    await tester.pumpAndSettle();

    // 1. Export my-data
    final exportTile = find.text('Xem / Tải dữ liệu cá nhân của tôi');
    await tester.scrollUntilVisible(exportTile, 300);
    await tester.pumpAndSettle();
    await tester.tap(exportTile);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Dữ liệu cá nhân của tôi'), findsOneWidget);
    expect(calls, contains('GET /api/v1/auth/my-data'));
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();

    // 2. Withdraw consent
    final withdrawTile = find.text('Rút lại sự đồng ý xử lý dữ liệu');
    await tester.scrollUntilVisible(withdrawTile, 300);
    await tester.pumpAndSettle();
    await tester.tap(withdrawTile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xác nhận rút đồng ý'));
    await tester.pumpAndSettle();
    expect(calls, contains('DELETE /api/v1/auth/consent'));

    // 3. Delete account -> navigates to Guest CitizenShellScreen
    final deleteTile = find.text('Xóa tài khoản & ẩn danh dữ liệu');
    await tester.scrollUntilVisible(deleteTile, 300);
    await tester.pumpAndSettle();
    await tester.tap(deleteTile);
    await tester.pumpAndSettle();

    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Secret123!');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Checkbox)));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Xóa tài khoản')));
    await tester.pumpAndSettle();

    expect(calls, contains('DELETE /api/v1/auth/account'));
    expect(deleteBody, contains('"confirmed":true'));
    expect(deleteBody, contains('Secret123!'));
    expect(reliefRepository.signedIn, isFalse);
    expect(find.byType(CitizenShellScreen), findsOneWidget);
  });
}
