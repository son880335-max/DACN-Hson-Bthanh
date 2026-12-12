import 'package:flutter/material.dart';

import '../data/relief_repository.dart';
import '../../features/citizen/screens/citizen_shell_screen.dart';
import 'sync_status.dart';

Future<void> signOut(BuildContext context) async {
  try {
    await reliefRepository.logout();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const CitizenShellScreen()),
      (_) => false,
    );
  } catch (_) {
    if (context.mounted) {
      showFailure(context, 'Chưa đăng xuất được. Hãy thử lại.');
    }
  }
}
