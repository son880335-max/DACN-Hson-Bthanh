import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flood_relief_app/core/data/api_client.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
import 'package:flood_relief_app/features/auth/screens/a03_citizen_register_screen.dart';
import 'package:flood_relief_app/features/auth/screens/a04_otp_verification_screen.dart';
import 'package:flood_relief_app/features/auth/screens/a05_forgot_password_screen.dart';
import 'package:flood_relief_app/features/auth/screens/a06_change_password_screen.dart';
import 'package:flood_relief_app/features/admin/screens/m20_admin_settings_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c20_profile_screen.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });
  testWidgets('A03CitizenRegisterScreen validates inputs and handles verified registration', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? lastPath;
    String? lastBody;

    final mockApi = ApiClient(
      client: MockClient((request) async {
        lastPath = request.url.path;
        lastBody = request.body;
        return http.Response(
          jsonEncode({'accepted': true, 'verification': 'verified'}),
          201,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);

    await tester.pumpWidget(const MaterialApp(
      home: A03CitizenRegisterScreen(),
    ));

    // Tap Tiếp tục khi form rỗng -> báo lỗi Họ và tên
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.text('Họ và tên cần ít nhất 2 ký tự.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Điền tên hợp lệ, bỏ trống SĐT
    await tester.enterText(find.byType(TextField).at(0), 'Nguyễn Văn A');
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.text('Vui lòng nhập số điện thoại.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Điền SĐT, mật khẩu quá ngắn
    await tester.enterText(find.byType(TextField).at(1), '0912345678');
    await tester.enterText(find.byType(TextField).at(3), '1234');
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu phải có ít nhất 8 ký tự.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Mật khẩu xác nhận không khớp
    await tester.enterText(find.byType(TextField).at(3), 'Password123!');
    await tester.enterText(find.byType(TextField).at(4), 'Password999!');
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu xác nhận không khớp.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Mật khẩu khớp nhưng chưa đồng ý Chính sách BVDLCN -> bị chặn trước khi gọi API
    await tester.enterText(find.byType(TextField).at(4), 'Password123!');
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(lastPath, isNull);
    expect(
      find.text('Vui lòng đồng ý Chính sách bảo vệ dữ liệu cá nhân trước khi đăng ký.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 4));

    // Tích đồng ý chính sách -> đăng ký thành công với consentVersion
    final consentCheckbox = find.byType(Checkbox);
    await tester.ensureVisible(consentCheckbox);
    await tester.tap(consentCheckbox);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(lastPath, contains('/auth/register'));
    expect(lastBody, contains('0912345678'));
    expect(lastBody, contains('"consentVersion":"2026.1"'));
  });

  testWidgets('A03CitizenRegisterScreen handles pending verification notice in demo', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = ApiClient(
      client: MockClient((request) async {
        return http.Response(
          jsonEncode({'accepted': true, 'verification': 'pending'}),
          201,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);

    await tester.pumpWidget(const MaterialApp(
      home: A03CitizenRegisterScreen(),
    ));

    await tester.enterText(find.byType(TextField).at(0), 'Nguyễn Văn B');
    await tester.enterText(find.byType(TextField).at(1), '0987654321');
    await tester.enterText(find.byType(TextField).at(3), 'pending-user-pass123');
    await tester.enterText(find.byType(TextField).at(4), 'pending-user-pass123');
    final consentCheckbox = find.byType(Checkbox);
    await tester.ensureVisible(consentCheckbox);
    await tester.tap(consentCheckbox);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tiếp tục'));
    await tester.pumpAndSettle();
    expect(find.text('Hệ thống xác minh số điện thoại tạm thời chưa sẵn sàng.'), findsOneWidget);
  });

  testWidgets('A06ChangePasswordScreen validates and updates password', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? lastBody;

    final mockApi = ApiClient(
      client: MockClient((request) async {
        lastBody = request.body;
        return http.Response(
          jsonEncode({'updated': true}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);

    await tester.pumpWidget(const MaterialApp(
      home: A06ChangePasswordScreen(),
    ));

    // Bấm lưu khi rỗng -> lỗi nhập mật khẩu hiện tại
    await tester.tap(find.text('Lưu mật khẩu mới'));
    await tester.pumpAndSettle();
    expect(find.text('Vui lòng nhập mật khẩu hiện tại.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Mật khẩu mới ngắn < 8
    await tester.enterText(find.byType(TextField).at(0), 'OldPass123!');
    await tester.enterText(find.byType(TextField).at(1), 'short');
    await tester.tap(find.text('Lưu mật khẩu mới'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu mới phải có ít nhất 8 ký tự.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Mật khẩu mới trùng cũ
    await tester.enterText(find.byType(TextField).at(1), 'OldPass123!');
    await tester.tap(find.text('Lưu mật khẩu mới'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu mới phải khác mật khẩu hiện tại.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Xác nhận không khớp
    await tester.enterText(find.byType(TextField).at(1), 'BrandNewPass123!');
    await tester.enterText(find.byType(TextField).at(2), 'MismatchPass123!');
    await tester.tap(find.text('Lưu mật khẩu mới'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu xác nhận không khớp.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));

    // Đổi thành công
    await tester.enterText(find.byType(TextField).at(2), 'BrandNewPass123!');
    await tester.tap(find.text('Lưu mật khẩu mới'));
    await tester.pumpAndSettle();
    expect(lastBody, contains('OldPass123!'));
    expect(lastBody, contains('BrandNewPass123!'));
  });

  testWidgets('C20ProfileScreen displays name and allows updating display name', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'PUT' && request.url.path.contains('/auth/me')) {
          final data = jsonDecode(request.body);
          return http.Response(
            jsonEncode({
              'id': 'test-uuid',
              'displayName': data['displayName'],
              'phone': '+84912345678',
              'role': 'citizen',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    reliefRepository.account = {
      'id': 'test-uuid',
      'displayName': 'Tên Ban Đầu',
      'phone': '+84912345678',
      'role': 'citizen',
    };

    await tester.pumpWidget(const MaterialApp(
      home: C20ProfileScreen(),
    ));

    expect(find.text('Tên Ban Đầu'), findsOneWidget);

    // Bấm icon sửa tên
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();

    expect(find.text('Đổi tên hiển thị'), findsOneWidget);

    // Điền tên mới vào TextField trong AlertDialog
    final dialogTextField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(dialogTextField, findsOneWidget);
    await tester.enterText(dialogTextField, 'Nguyễn Văn Đã Sửa');

    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();

    expect(find.text('Nguyễn Văn Đã Sửa'), findsOneWidget);
    expect(find.textContaining('Đã cập nhật tên hiển thị'), findsOneWidget);
  });

  testWidgets('A04OtpVerificationScreen verifies OTP and displays server expiry error', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var attempt = 0;
    final mockApi = ApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/verify')) {
          attempt++;
          if (attempt == 1) {
            return http.Response(
              jsonEncode({'code': 'OTP_EXPIRED', 'message': 'Mã OTP đã hết hạn. Vui lòng yêu cầu gửi lại mã mới.'}),
              422,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode({'verified': true}),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(
      home: A04OtpVerificationScreen(
        phoneNumber: '+84912345678',
        nextAction: 'register',
        initialResendAfterSeconds: 0,
      ),
    ));

    for (var i = 0; i < 6; i++) {
      await tester.enterText(find.byType(TextField).at(i), '${i + 1}');
    }
    await tester.tap(find.text('Xác nhận'));
    await tester.pumpAndSettle();
    expect(find.text('Mã OTP đã hết hạn. Vui lòng yêu cầu gửi lại mã mới.'), findsWidgets);

    await tester.tap(find.text('Xác nhận'));
    await tester.pumpAndSettle();
    expect(attempt, 2);
  });

  testWidgets('A05ForgotPasswordScreen transitions to A04 and confirms new password', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? confirmedBody;
    final mockApi = ApiClient(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/recovery')) {
          return http.Response(
            jsonEncode({'accepted': true, 'verification': 'pending', 'resendAfterSeconds': 30}),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path.endsWith('/auth/recovery/confirm')) {
          confirmedBody = request.body;
          return http.Response(
            jsonEncode({'reset': true}),
            201,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(
      home: A05ForgotPasswordScreen(),
    ));

    await tester.enterText(find.byType(TextField), '0912345678');
    await tester.tap(find.text('Gửi mã xác minh'));
    await tester.pumpAndSettle();

    expect(find.text('Nhập mã xác minh'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tester.enterText(find.byType(TextField).at(i), '${i + 1}');
    }
    await tester.enterText(find.byType(TextField).at(6), 'RecoveredPass123!');
    await tester.enterText(find.byType(TextField).at(7), 'RecoveredPass123!');
    final submitBtn = find.widgetWithText(AppButton, 'Đặt lại mật khẩu');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(confirmedBody, contains('RecoveredPass123!'));
    expect(confirmedBody, contains('123456'));
  });

  testWidgets('M20AdminSettingsScreen loads and saves OTP limits', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? savedBody;
    final mockApi = ApiClient(
      client: MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/admin/settings/otp-limits')) {
          return http.Response(
            jsonEncode({
              'maxSendsPerHour': 5,
              'maxSendsPerDay': 15,
              'resendCooldownSeconds': 60,
              'ttlMinutes': 5,
              'maxVerifyAttempts': 5,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.method == 'PUT' && request.url.path.endsWith('/admin/settings/otp-limits')) {
          savedBody = request.body;
          return http.Response(request.body, 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response('{}', 200, headers: {'content-type': 'application/json'});
      }),
    );

    reliefRepository = ReliefRepository(api: mockApi);
    await tester.pumpWidget(const MaterialApp(home: M20AdminSettingsScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), '4');
    await tester.tap(find.text('Lưu cấu hình OTP'));
    await tester.pumpAndSettle();

    expect(savedBody, contains('"maxSendsPerHour":4'));
  });
}
