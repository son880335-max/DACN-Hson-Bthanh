import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/offline_pack_store.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/data/vietnam_regions.dart';
import 'package:flood_relief_app/core/data/vault.dart';
import 'package:flood_relief_app/features/admin/screens/m20_admin_settings_screen.dart';
import 'package:flood_relief_app/features/rescue/screens/r17_offline_download_screen.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    offlinePackStore = _MemoryOfflinePackStore();
  });

  test('OfflinePackStore downloads, validates magic header, lists, and deletes .pmtiles packs', () async {
    final tmpDir = await Directory.systemTemp.createTemp('pmtiles_test_');
    addTearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    final store = OfflinePackStore(
      directoryResolver: () async => tmpDir,
      client: MockClient.streaming((req, _) async {
        if (req.url.path.endsWith('bad.pmtiles')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode('<html>not a pmtiles</html>')),
            200,
          );
        }
        final header = utf8.encode('PMTiles\x03mock-vector-data');
        return http.StreamedResponse(
          Stream.value(header),
          200,
          contentLength: header.length,
        );
      }),
    );

    await expectLater(
      store.downloadPack(url: 'https://cdn.example.com/pmtiles/bad.pmtiles', filename: 'bad.pmtiles'),
      throwsFormatException,
    );

    final downloaded = await store.downloadPack(
      url: 'https://cdn.example.com/pmtiles/thanh-pho-da-nang.pmtiles',
      filename: 'thanh-pho-da-nang.pmtiles',
    );
    expect(downloaded.filename, 'thanh-pho-da-nang.pmtiles');
    expect(downloaded.sizeBytes, greaterThan(7));

    final list = await store.listDownloaded();
    expect(list.length, 1);

    await store.deletePack('thanh-pho-da-nang.pmtiles');
    expect(await store.listDownloaded(), isEmpty);
  });

  test('AES-GCM SQLite vault preserves FIFO queue order, quarantines 409 conflicts, and wipes expired/logged-out citizen PII', () async {
    final tmpDbDir = await Directory.systemTemp.createTemp('vault_fifo_');
    databaseFactoryFfi.setDatabasesPath(tmpDbDir.path);
    addTearDown(() async {
      await reliefRepository.logout();
      if (await tmpDbDir.exists()) await tmpDbDir.delete(recursive: true);
    });

    const rescueId = '00000000-0000-4000-8000-000000000077';
    const task1 = '11111111-1111-4000-8000-000000000001';
    const task2 = '22222222-2222-4000-8000-000000000002';

    var online = true;
    final sentActions = <String>[];
    final reportedConflicts = <String>[];

    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/auth/login')) {
          return http.Response(
            jsonEncode({
              'token': 'tok-rescue',
              'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 2)).toIso8601String(),
              'account': {'id': rescueId, 'role': 'rescue', 'displayName': 'Đội Thử', 'phone': '+84919000111'},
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
                  'id': task1,
                  'revision': 1,
                  'status': 'accepted',
                  'people': 3,
                  'urgency': 'Khẩn cấp',
                  'types': ['Sơ tán'],
                  'data': {'address': 'Xóm 1'},
                  'contact': {'name': 'Anh A', 'phone': '+84912345001'},
                  'location': {'latitude': 20.88, 'longitude': 105.62},
                  'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
                },
                {
                  'id': task2,
                  'revision': 5,
                  'status': 'accepted',
                  'people': 2,
                  'urgency': 'Cao',
                  'types': ['Nước uống'],
                  'data': {'address': 'Xóm 2 (hết hạn PII)'},
                  'contact': {'name': 'Chị B', 'phone': '+84912345002'},
                  'location': {'latitude': 20.89, 'longitude': 105.63},
                  // Đã hết hạn PII -> phải tự xóa ngay
                  'expiresAt': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
                },
              ],
              'hazards': [],
            }),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'POST' && req.url.path.contains('/dispatch/') && req.url.path.endsWith('/actions')) {
          if (!online) throw http.ClientException('No connection');
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final id = req.url.pathSegments[req.url.pathSegments.length - 2];
          final progress = body['command']?['progress']?.toString() ?? body['command']?['action']?.toString() ?? '';
          if (id == task2) {
            return http.Response(
              jsonEncode({'code': 'STALE_TASK', 'message': 'Nhiệm vụ đã được điều phối khác cập nhật.'}),
              409,
              headers: jsonHeaders,
            );
          }
          sentActions.add('$id:$progress');
          return http.Response(
            jsonEncode({'id': id, 'revision': (body['revision'] as int) + 1, 'status': progress}),
            201,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/dispatch/offline-conflicts')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          reportedConflicts.add(body['taskId'].toString());
          return http.Response(jsonEncode({'id': 'conf-1', 'status': 'pending'}), 201, headers: jsonHeaders);
        }
        return http.Response('{"items":[]}', 200, headers: jsonHeaders);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi, openStore: openVault);
    await reliefRepository.login('+84919000111', 'pass', 'rescue');
    await reliefRepository.downloadRescueOfflineBundle();

    // Chỉ còn 1 nhiệm vụ chưa hết hạn PII (task2 đã tự động bị loại do quá hạn 24h)
    expect(reliefRepository.rescueOfflineTasks.length, 1);
    expect(reliefRepository.rescueOfflineTasks.first['id'], task1);

    // Mất mạng: xếp hàng đợi FIFO (travelling -> arrived cho task1, và xung đột 409 trên task2)
    online = false;
    await reliefRepository.queueRescueAction(task1, 1, {'action': 'progress', 'progress': 'travelling'}, seqOverride: 100);
    await reliefRepository.queueRescueAction(task1, 2, {'action': 'progress', 'progress': 'arrived'}, seqOverride: 200);
    await reliefRepository.queueRescueAction(task2, 5, {'action': 'progress', 'progress': 'travelling'}, seqOverride: 300);
    expect(reliefRepository.rescueOutbox.length, 3);

    // Có mạng trở lại: đồng bộ đúng thứ tự FIFO, task2 409 bị cách ly và báo máy chủ, không làm mất dữ liệu task1
    online = true;
    await reliefRepository.flushRescueOutbox();
    expect(sentActions, ['$task1:travelling', '$task1:arrived']);
    expect(reliefRepository.rescueOutbox, isEmpty);
    expect(reliefRepository.rescueConflicts.length, 1);
    expect(reportedConflicts, [task2]);

    // Trả nhiệm vụ hoặc đăng xuất phải xóa PII công dân trong kho cục bộ
    await reliefRepository.logout();
    expect(reliefRepository.rescueOfflineTasks, isEmpty);
    final vault = await openVault(rescueId);
    expect(await vault.read('rescue_bundle'), isNull);
    await vault.close();
  });

  testWidgets('R17OfflineDownloadScreen downloads bundle and .pmtiles pack, and M20 resolves conflicts', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    offlinePackStore = _MemoryOfflinePackStore(
      client: MockClient.streaming((req, _) async {
        final header = utf8.encode('PMTiles\x03tile-bytes');
        return http.StreamedResponse(Stream.value(header), 200, contentLength: header.length);
      }),
    );

    var conflictResolved = false;
    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/map/packs')) {
          return http.Response(
            jsonEncode({
              'items': [
                {'province': 'Thành phố Hà Nội', 'filename': 'thanh-pho-ha-noi.pmtiles', 'url': 'https://cdn.example.com/thanh-pho-ha-noi.pmtiles'},
              ],
            }),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/teams/me')) {
          return http.Response(
            jsonEncode({'teamName': 'Đội 1', 'province': 'Thành phố Hà Nội', 'status': 'approved'}),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/dispatch')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 't-off-1',
                  'revision': 2,
                  'status': 'waiting',
                  'people': 4,
                  'urgency': 'Khẩn cấp',
                  'types': ['Sơ tán'],
                  'region': 'Thôn Nam Hải, Hà Nội',
                  'contact': {'name': 'Nguyễn Văn A'},
                },
              ],
            }),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/dispatch/offline-bundle')) {
          return http.Response(
            jsonEncode({
              'generatedAt': DateTime.now().toUtc().toIso8601String(),
              'province': 'Thành phố Hà Nội',
              'piiExpiresHours': 24,
              'tasks': [],
              'availableTasks': [
                {
                  'id': 't-off-1',
                  'revision': 2,
                  'status': 'waiting',
                  'people': 4,
                  'urgency': 'Khẩn cấp',
                  'types': ['Sơ tán'],
                  'data': {'address': 'Thôn Nam Hải, Hà Nội'},
                  'contact': {'name': 'Nguyễn Văn A', 'phone': '+84912000999'},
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
        if (req.method == 'GET' && req.url.path.endsWith('/admin/settings/otp-limits')) {
          return http.Response(jsonEncode({'maxSendsPerHour': 5, 'maxSendsPerDay': 15, 'resendCooldownSeconds': 60, 'ttlMinutes': 5, 'maxVerifyAttempts': 5}), 200, headers: jsonHeaders);
        }
        if (req.method == 'GET' && req.url.path.endsWith('/admin/offline-conflicts')) {
          return http.Response(
            jsonEncode({
              'items': conflictResolved
                  ? []
                  : [
                      {
                        'id': 'conf-99',
                        'taskId': 't-off-1',
                        'rescuerName': 'Đội Xuồng 01',
                        'action': 'progress:travelling',
                        'conflictReason': 'STALE_TASK: Nhiệm vụ đã đổi đội',
                      },
                    ],
            }),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/admin/offline-conflicts/conf-99/resolve')) {
          conflictResolved = true;
          return http.Response(jsonEncode({'id': 'conf-99', 'resolutionStatus': 'resolved'}), 201, headers: jsonHeaders);
        }
        return http.Response('{"items":[]}', 200, headers: jsonHeaders);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi)
      ..account = {'id': 'r1', 'role': 'rescue', 'displayName': 'Đội 1'};

    await tester.pumpWidget(const MaterialApp(home: R17OfflineDownloadScreen()));
    await tester.pumpAndSettle();

    expect(find.textContaining('Nguyễn Văn A'), findsOneWidget);
    // Đơn chưa nhận không có nút Chỉ đường
    expect(find.text('Chỉ đường'), findsNothing);
    expect(find.text('Nhận nhiệm vụ'), findsOneWidget);

    await tester.tap(find.text('Tải khu vực'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Xem bản đồ đã tải'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: M20AdminSettingsScreen()));
    await tester.pumpAndSettle();
    final resolveConflictBtn = find.text('Đánh dấu đã đối soát');
    await tester.ensureVisible(resolveConflictBtn);
    await tester.tap(resolveConflictBtn);
    await tester.pumpAndSettle();
    expect(conflictResolved, isTrue);
  });
}

class _MemoryOfflinePackStore implements OfflinePackStore {
  _MemoryOfflinePackStore({this.client});
  final http.Client? client;
  final List<DownloadedMapPack> _packs = [];

  @override
  Future<List<DownloadedMapPack>> listDownloaded() async => List.unmodifiable(_packs);

  @override
  Future<DownloadedMapPack> downloadPack({
    required String url,
    required String filename,
    void Function(int received, int? total)? onProgress,
  }) async {
    if (client != null) {
      final resp = await client!.send(http.Request('GET', Uri.parse(url)));
      await resp.stream.toBytes();
    }
    final pack = DownloadedMapPack(
      filename: filename,
      path: '/mem/pmtiles/$filename',
      sizeBytes: 18,
      modifiedAt: DateTime.now(),
    );
    _packs.removeWhere((p) => p.filename == filename);
    _packs.add(pack);
    return pack;
  }

  @override
  Future<DownloadedMapPack> downloadRegion({
    required String province,
    required ProvinceBounds bounds,
    String? styleUrl,
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(1.0);
    final pack = DownloadedMapPack(
      filename: 'region:1',
      path: styleUrl ?? 'file:///mock/style.json',
      sizeBytes: 2048,
      modifiedAt: DateTime.now(),
      province: province,
      regionId: 1,
      centerLat: bounds.centerLat,
      centerLon: bounds.centerLon,
      isComplete: true,
    );
    _packs.removeWhere((p) => p.province == province);
    _packs.add(pack);
    return pack;
  }

  @override
  Future<void> deletePack(String filename) async {
    _packs.removeWhere((p) => p.filename == filename);
  }
}

