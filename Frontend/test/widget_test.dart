import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flood_relief_app/core/data/relief_repository.dart';
import 'package:flood_relief_app/features/auth/screens/a01_role_selection_screen.dart';
import 'package:flood_relief_app/features/citizen/screens/citizen_shell_screen.dart';
import 'package:flood_relief_app/main.dart';

void main() {
  testWidgets('App loads directly into Citizen Guest mode without login', (WidgetTester tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    FlutterSecureStorage.setMockInitialValues({});
    reliefRepository = ReliefRepository();

    await tester.pumpWidget(const FloodReliefApp());
    await tester.pumpAndSettle();

    expect(find.byType(CitizenShellScreen), findsOneWidget);
    expect(find.byType(A01RoleSelectionScreen), findsNothing);
    expect(find.text('Cứu trợ lũ lụt'), findsOneWidget);
    expect(find.text('Cứu trợ đồng bào lũ lụt'), findsNothing);
    expect(find.text('Báo cáo khẩn cấp (SOS)'), findsOneWidget);
    expect(find.text('Gửi yêu cầu hỗ trợ'), findsOneWidget);
    expect(find.text('Mất mạng? Gửi tin nhắn SMS cứu trợ'), findsOneWidget);
  });
}
