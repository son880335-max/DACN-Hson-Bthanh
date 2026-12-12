import 'package:flutter/material.dart';

import '../../../core/data/relief_repository.dart';
import '../../dispatch/dispatch_screen.dart';

/// Wrapper đồng nhất đưa mọi truy cập chi tiết nhiệm vụ của đội cứu hộ
/// về [DispatchDetail] (hỗ trợ đầy đủ cả trực tuyến và ngoại tuyến).
class R12AssignedTaskDetailScreen extends StatelessWidget {
  final String taskId;

  const R12AssignedTaskDetailScreen({super.key, required this.taskId});

  @override
  Widget build(BuildContext context) {
    final cached = reliefRepository.rescueOfflineTasks
        .where((t) => t['id']?.toString() == taskId)
        .firstOrNull;
    final item = cached ??
        <String, dynamic>{
          'id': taskId,
          'revision': 1,
          'status': 'accepted',
          'urgency': 'Khẩn cấp',
          'people': 1,
          'types': const <String>[],
        };
    return DispatchDetail(
      item: item,
      mode: 'assigned',
      initialOfflineData: cached,
    );
  }
}
