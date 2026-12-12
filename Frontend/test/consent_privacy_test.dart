import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flood_relief_app/core/widgets/app_button.dart';
import 'package:flood_relief_app/features/citizen/screens/c06_request_wizard_step4_review_submit_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/c21_data_privacy_screen.dart';

void main() {
  testWidgets('C21DataPrivacyScreen displays friendly data usage categories without legal jargon', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: C21DataPrivacyScreen(),
    ));

    expect(find.text('Thông tin sử dụng dữ liệu'), findsOneWidget);
    expect(find.text('Bảo vệ thông tin cá nhân'), findsOneWidget);
    expect(find.textContaining('Số điện thoại & Họ tên'), findsOneWidget);
    expect(find.textContaining('Vị trí GPS & Địa chỉ'), findsOneWidget);
    expect(find.textContaining('Nghị định 13/2023/NĐ-CP'), findsNothing);
    expect(find.textContaining('Luật số 91/2025/QH15'), findsNothing);
  });

  testWidgets('C06 ReviewSubmit locks submit button until consent checkbox is ticked', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: C06RequestWizardStep4ReviewSubmitScreen(
        reliefTypes: ['Thực phẩm'],
        totalPeople: 3,
        urgency: 'Cao',
        address: 'Thôn 1, Xã Lũ',
        landmark: 'Gần cây đa',
        photosCount: 0,
        photoNote: '',
      ),
    ));

    // Scroll down to make checkbox visible
    final checkboxFinder = find.byType(Checkbox);
    await tester.scrollUntilVisible(checkboxFinder, 200);
    await tester.pumpAndSettle();

    // Verify checkbox exists
    expect(checkboxFinder, findsOneWidget);
    expect(
      find.textContaining('Tôi đồng ý cung cấp số điện thoại và vị trí'),
      findsOneWidget,
    );

    // Initial state: unticked and submit disabled
    final checkbox = tester.widget<Checkbox>(checkboxFinder);
    expect(checkbox.value, isFalse);

    final submitButton = find.widgetWithText(AppButton, 'Gửi yêu cầu cứu trợ');
    expect(submitButton, findsOneWidget);
    expect(tester.widget<AppButton>(submitButton).onPressed, isNull);

    // Tap checkbox to tick -> submit becomes enabled
    await tester.tap(checkboxFinder);
    await tester.pumpAndSettle();

    final tickedCheckbox = tester.widget<Checkbox>(checkboxFinder);
    expect(tickedCheckbox.value, isTrue);
    expect(tester.widget<AppButton>(submitButton).onPressed, isNotNull);
  });
}
