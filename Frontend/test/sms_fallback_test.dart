import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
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
    expect(find.text('Hướng dẫn gửi SMS khi mất Internet'), findsNothing);
    expect(find.text('Sao chép cú pháp SMS'), findsNothing);
    expect(find.text('Mô tả sơ qua về tình trạng'), findsOneWidget);
    expect(find.text('Cứu hộ / Sơ tán (CUU HO)'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Mở ứng dụng SMS để gửi'), findsOneWidget);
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
}

