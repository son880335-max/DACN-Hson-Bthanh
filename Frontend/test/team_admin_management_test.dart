import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
import 'package:flood_relief_app/features/auth/screens/r02_rescue_register_screen.dart';
import 'package:flood_relief_app/features/rescue/screens/r06_my_team_screen.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('R02RescueRegisterScreen validates and submits 34-province team profile', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? postedBody;
    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/teams/register')) {
          postedBody = req.body;
          return http.Response(
            jsonEncode({'accepted': true, 'verification': 'verified'}),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(home: R02RescueRegisterScreen()));

    await tester.enterText(find.byType(TextField).at(0), 'Đội Cứu Trợ Sông Hồng');
    await tester.enterText(find.byType(TextField).at(1), 'Lê Văn Bình');
    await tester.enterText(find.byType(TextField).at(3), '0983234567');
    await tester.enterText(find.byType(TextField).at(5), 'Xã Nam Phương Tiến, Xã Tân Tiến');
    await tester.enterText(find.byType(TextField).at(9), 'StrongTeamPass123!');
    await tester.enterText(find.byType(TextField).at(10), 'StrongTeamPass123!');

    final submit = find.widgetWithText(AppButton, 'Gửi hồ sơ đăng ký');
    expect(tester.widget<AppButton>(submit).onPressed, isNull);

    final checkbox = find.byType(Checkbox);
    await tester.ensureVisible(checkbox);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();

    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(postedBody, contains('Thành phố Hà Nội'));
    expect(postedBody, contains('Xã Nam Phương Tiến'));
  });

  testWidgets('R06MyTeamScreen displays rejection reason and updates profile', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? putBody;
    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/teams/me')) {
          return http.Response(
            jsonEncode({
              'accountId': 't1',
              'teamName': 'Đội Hương Thủy',
              'leaderName': 'Lê Văn Bình',
              'leaderIdNumber': '',
              'contactPhone': '+84983234567',
              'province': 'Thành phố Huế',
              'communes': ['Phường Hương Thủy'],
              'memberCount': 5,
              'vehicles': '02 xuồng máy',
              'supplies': '10 áo phao',
              'capabilities': 'Sơ tán',
              'status': 'rejected',
              'reviewReason': 'Cần bổ sung ảnh phương tiện',
              'documents': [],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'PUT' && req.url.path.endsWith('/teams/me')) {
          putBody = req.body;
          return http.Response(
            jsonEncode({'teamName': 'Đội Hương Thủy', 'status': 'pending', 'reviewReason': ''}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(home: R06MyTeamScreen()));
    await tester.pumpAndSettle();

    expect(find.textContaining('Cần bổ sung ảnh phương tiện'), findsOneWidget);
    final saveBtn = find.widgetWithText(AppButton, 'Cập nhật và gửi duyệt lại');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(putBody, contains('Thành phố Huế'));
  });

  testWidgets('R06MyTeamScreen approved team locks identity/communes/docs and only edits 4 operational fields', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? putBody;
    final mockApi = ApiClient(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/teams/me')) {
          return http.Response(
            jsonEncode({
              'accountId': 't-app',
              'teamName': 'Đội Cứu Hộ Sông Hương',
              'leaderName': 'Nguyễn Văn Hùng',
              'leaderIdNumber': '046090001234',
              'contactPhone': '+84983234999',
              'province': 'Thành phố Huế',
              'communes': ['Phường Phú Hội'],
              'memberCount': 6,
              'vehicles': '02 ca nô',
              'supplies': '20 áo phao',
              'capabilities': 'Sơ tán',
              'status': 'approved',
              'reviewReason': '',
              'documents': [],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'PUT' && req.url.path.endsWith('/teams/me')) {
          putBody = req.body;
          return http.Response(
            jsonEncode({'teamName': 'Đội Cứu Hộ Sông Hương', 'status': 'approved', 'reviewReason': ''}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200);
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(home: R06MyTeamScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Đội Cứu Hộ Sông Hương'), findsOneWidget);
    expect(find.text('Tải ảnh/giấy tờ xác minh'), findsNothing);
    // Only 3 editable TextFields exist: vehicles, supplies, capabilities (plus memberCount +/- buttons)
    expect(find.byType(TextField), findsNWidgets(3));

    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.enterText(find.byType(TextField).at(0), '03 ca nô');
    final saveBtn = find.widgetWithText(AppButton, 'Lưu thay đổi');
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    final sent = jsonDecode(putBody!) as Map<String, dynamic>;
    expect(sent.keys.toSet(), {'memberCount', 'vehicles', 'supplies', 'capabilities'});
    expect(sent['memberCount'], 7);
    expect(sent['vehicles'], '03 ca nô');
  });
}

