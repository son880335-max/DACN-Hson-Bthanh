import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
import 'package:flood_relief_app/features/admin/screens/m20_admin_settings_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c15_sms_request_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c20_profile_screen.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('C15SmsRequestScreen formats accent-free SMS and hides simulator button', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/sms/config')) {
          return http.Response(
            jsonEncode({
              'gatewayPhone': '0900112233',
              'gatewayConfigured': true,
              'requirePin': true,
              'hasSmsPin': true,
              'simulatorEnabled': true,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{"items":[]}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi)
      ..account = {'id': 'c1', 'role': 'citizen', 'phone': '+84912345678', 'displayName': 'Dân'};

    await tester.pumpWidget(const MaterialApp(home: C15SmsRequestScreen()));
    await tester.pumpAndSettle();

    expect(find.textContaining('0900112233'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), '2468');
    await tester.enterText(find.byType(TextField).at(1), 'Thôn Nam Hải, Chương Mỹ');
    await tester.pump();

    expect(find.textContaining('CUUTRO 2468 KC 1 CUU HO | Thon Nam Hai, Chuong My'), findsOneWidget);
    expect(find.textContaining('mô phỏng'), findsNothing);
    expect(find.widgetWithText(AppButton, 'Mở ứng dụng SMS để gửi'), findsOneWidget);

    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map?)?['text']?.toString();
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final copyBtn = find.widgetWithText(AppButton, 'Sao chép cú pháp SMS');
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();

    expect(copiedText, 'CUUTRO 2468 KC 1 CUU HO | Thon Nam Hai, Chuong My');
    expect(find.text('Đã sao chép cú pháp SMS cứu trợ.'), findsOneWidget);
  });

  testWidgets('C15SmsRequestScreen defaults to no PIN when requirePin=false and C20 removes SMS & PIN items', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/sms/config')) {
          return http.Response(
            jsonEncode({
              'gatewayPhone': '0900112233',
              'gatewayConfigured': true,
              'requirePin': false,
              'hasSmsPin': false,
              'simulatorEnabled': false,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi)
      ..account = {'id': 'c1', 'role': 'citizen', 'phone': '+84912345678', 'displayName': 'An'};

    await tester.pumpWidget(const MaterialApp(home: C15SmsRequestScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Thôn Nam Hải');
    await tester.pump();
    expect(find.textContaining('CUUTRO KC 1 CUU HO | Thon Nam Hai'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: C20ProfileScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Gửi yêu cầu cứu trợ qua SMS'), findsNothing);
    expect(find.text('Thiết lập mã PIN SMS cứu trợ'), findsNothing);

    final contactTile = find.text('Liên hệ góp ý / Báo lỗi kỹ thuật');
    await tester.ensureVisible(contactTile);
    await tester.tap(contactTile);
    await tester.pumpAndSettle();
    expect(find.text('son880335@gmail.com'), findsWidgets);
  });

  testWidgets('M20AdminSettingsScreen updates SMS settings and resolves technical queue item', (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    bool smsSaved = false;
    bool queueResolved = false;
    final mockApi = ApiClient(
      client: MockClient((req) async {
        const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
        if (req.method == 'GET' && req.url.path.endsWith('/admin/settings/otp-limits')) {
          return http.Response(
            jsonEncode({'maxSendsPerHour': 5, 'maxSendsPerDay': 15, 'resendCooldownSeconds': 60, 'ttlMinutes': 5, 'maxVerifyAttempts': 5}),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'GET' && req.url.path.endsWith('/admin/sms/settings')) {
          return http.Response(
            jsonEncode({'maxPerHour': 3, 'maxPerDay': 10, 'requirePin': true, 'gatewayPhone': '0900112233', 'webhookEnabled': true}),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'PUT' && req.url.path.endsWith('/admin/sms/settings')) {
          smsSaved = true;
          return http.Response(req.body, 200, headers: jsonHeaders);
        }
        if (req.method == 'GET' && req.url.path.endsWith('/admin/sms/queue')) {
          return http.Response(
            jsonEncode({
              'items': queueResolved
                  ? []
                  : [
                      {
                        'id': 'sms-q-1',
                        'phone': '+84912345678',
                        'body': 'CUU HO KHAN',
                        'errorCode': 'INVALID_SMS_SYNTAX',
                        'errorReason': 'Thiếu dấu |',
                      },
                    ],
            }),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/admin/sms/queue/sms-q-1/resolve')) {
          queueResolved = true;
          return http.Response(jsonEncode({'id': 'sms-q-1', 'status': 'processed'}), 201, headers: jsonHeaders);
        }
        return http.Response('{"items":[]}', 200, headers: jsonHeaders);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(home: M20AdminSettingsScreen()));
    await tester.pumpAndSettle();

    final saveSmsBtn = find.widgetWithText(AppButton, 'Lưu cấu hình SMS');
    await tester.ensureVisible(saveSmsBtn);
    await tester.tap(saveSmsBtn);
    await tester.pumpAndSettle();
    expect(smsSaved, isTrue);

    final resolveBtn = find.text('Đánh dấu xong');
    await tester.ensureVisible(resolveBtn);
    await tester.tap(resolveBtn);
    await tester.pumpAndSettle();
    expect(queueResolved, isTrue);
  });
}

