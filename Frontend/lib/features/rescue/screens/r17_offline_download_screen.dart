import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/offline_pack_store.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/data/vietnam_regions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/widgets/vietnam_map_widget.dart';
import '../../dispatch/dispatch_screen.dart';
import 'r13_rescue_navigation_route_screen.dart';

class R17OfflineDownloadScreen extends StatefulWidget {
  final bool embedded;
  const R17OfflineDownloadScreen({super.key, this.embedded = false});

  @override
  State<R17OfflineDownloadScreen> createState() =>
      _R17OfflineDownloadScreenState();
}

class _R17OfflineDownloadScreenState extends State<R17OfflineDownloadScreen> {
  bool _downloadingBundle = false;
  bool _syncingOutbox = false;
  String? _downloadingProvince;
  double _downloadProgress = 0.0;
  String _selectedProvince = vietnamProvinces.first;
  List<DownloadedMapPack> _downloadedPacks = [];

  @override
  void initState() {
    super.initState();
    reliefRepository.addListener(_onRepoChanged);
    _initLoad();
  }

  @override
  void dispose() {
    reliefRepository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _initLoad() async {
    await reliefRepository.purgeExpiredRescueBundles(notify: false);
    await _loadLocalPacks();
  }

  Future<void> _loadLocalPacks() async {
    try {
      final list = await offlinePackStore.listDownloaded();
      if (mounted) setState(() => _downloadedPacks = list);
    } catch (_) {
      // Bỏ qua lỗi đọc thư mục trong môi trường test không có filesystem.
    }
  }

  Future<void> _downloadBundle() async {
    setState(() => _downloadingBundle = true);
    try {
      final res = await reliefRepository.downloadRescueOfflineBundle();
      if (!mounted) return;
      final count = (res['tasks'] as List? ?? []).length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã lưu $count nhiệm vụ để xem khi mất mạng.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, 'Không tải được gói nhiệm vụ: $e');
    } finally {
      if (mounted) setState(() => _downloadingBundle = false);
    }
  }

  Future<void> _downloadSelectedPack() async {
    final bounds = vietnamProvinceBounds[_selectedProvince];
    if (bounds == null) {
      showFailure(context, 'Vui lòng chọn tỉnh/thành phố hợp lệ.');
      return;
    }
    setState(() {
      _downloadingProvince = _selectedProvince;
      _downloadProgress = 0.0;
    });
    try {
      await offlinePackStore.downloadRegion(
        province: _selectedProvince,
        bounds: bounds,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      await _loadLocalPacks();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã tải xong bản đồ ngoại tuyến $_selectedProvince.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } catch (e) {
      if (mounted) {
        showFailure(
          context,
          'Chưa tải được bản đồ ngoại tuyến ($e). Bạn cần mở kết nối mạng trong lúc tải.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _downloadingProvince = null;
          _downloadProgress = 0.0;
        });
      }
    }
  }

  void _previewDownloadedPack(DownloadedMapPack pack) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(pack.province.isNotEmpty ? pack.province : pack.filename),
        content: SizedBox(
          width: 400,
          child: VietnamMapWidget(
            height: 300,
            centerLat: pack.centerLat ?? 16.0,
            centerLon: pack.centerLon ?? 107.5,
            zoom: 9.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Future<void> _deletePack(String filename) async {
    await offlinePackStore.deletePack(filename);
    await _loadLocalPacks();
  }

  Future<void> _enqueueOfflineProgress(
    Map<String, dynamic> task,
    String nextProgress,
  ) async {
    try {
      final res = await reliefRepository.queueRescueAction(
        task['id'].toString(),
        (task['revision'] as num?)?.toInt() ?? 1,
        {'action': 'progress', 'progress': nextProgress},
      );
      if (!mounted) return;
      final queued = res['queued'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            queued
                ? 'Đã lưu tạm. Sẽ tự gửi khi có mạng.'
                : 'Đã cập nhật trạng thái nhiệm vụ.',
          ),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    }
  }

  Future<void> _syncNow() async {
    setState(() => _syncingOutbox = true);
    try {
      await reliefRepository.flushRescueOutbox();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã đồng bộ dữ liệu.'),
          backgroundColor: AppColors.primary,
        ),
      );
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } finally {
      if (mounted) setState(() => _syncingOutbox = false);
    }
  }

  Future<void> _openTaskDetail(Map<String, dynamic> task) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DispatchDetail(
          item: task,
          mode: 'assigned',
          initialOfflineData: task,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _openNavigation({Map<String, dynamic>? task}) {
    final openTasks = reliefRepository.rescueOfflineTasks.where((t) {
      final status = (t['status'] ?? '').toString();
      final stage = (t['stage'] ?? '').toString();
      return status != 'completed' &&
          status != 'cancelled' &&
          stage != 'completed' &&
          stage != 'cancelled';
    }).toList();
    final firstTask = task ?? openTasks.firstOrNull;
    final loc = firstTask?['location'] as Map?;
    final data = firstTask?['data'] as Map?;
    final packPath = _downloadedPacks.isNotEmpty &&
            _downloadedPacks.first.path.endsWith('.pmtiles')
        ? _downloadedPacks.first.path
        : null;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => R13RescueNavigationRouteScreen(
          taskId: firstTask?['id']?.toString() ?? '',
          address: (data?['address'] ?? firstTask?['region'] ?? '').toString(),
          targetLat: (loc?['latitude'] as num?)?.toDouble(),
          targetLon: (loc?['longitude'] as num?)?.toDouble(),
          offlinePmtilesPath: packPath,
          tasks: openTasks,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tasks = reliefRepository.rescueOfflineTasks.where((t) {
      final status = (t['status'] ?? '').toString();
      final stage = (t['stage'] ?? '').toString();
      return status != 'completed' &&
          status != 'cancelled' &&
          stage != 'completed' &&
          stage != 'cancelled';
    }).toList();
    final outbox = reliefRepository.rescueOutbox;
    final conflicts = reliefRepository.rescueConflicts;
    final totalPeople = tasks.fold<int>(
      0,
      (sum, item) => sum + ((item['people'] as num?)?.toInt() ?? 0),
    );

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Ngoại tuyến & Bản đồ 34 tỉnh',
        showBackButton: !widget.embedded,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Tải gói nhiệm vụ & cảnh báo
                    AppButton(
                      text: 'Tải gói nhiệm vụ & cảnh báo ngoại tuyến',
                      icon: Icons.cloud_download,
                      isLoading: _downloadingBundle,
                      onPressed: _downloadBundle,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Liên hệ người dân chỉ lưu tạm tối đa 24 giờ và tự xóa khi hoàn thành hoặc đăng xuất.',
                      style: AppTypography.secondary.copyWith(fontSize: 12),
                    ),
                    if (tasks.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () =>
                              reliefRepository.clearAllRescueBundlePii(),
                          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                          label: const Text('Xóa dữ liệu liên hệ đã lưu'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    // Tóm tắt nhiệm vụ ngoại tuyến
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _stat('Nhiệm vụ', '${tasks.length}'),
                          _stat('Số người', '$totalPeople'),
                          _stat('Chờ đồng bộ', '${outbox.length}'),
                          _stat('Xung đột', '${conflicts.length}'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Xung đột đồng bộ cần chú ý (US-079)
                    if (conflicts.isNotEmpty) ...[
                      Text(
                        'Xung đột đồng bộ ngoại tuyến (${conflicts.length})',
                        style: AppTypography.sectionTitle.copyWith(
                          color: AppColors.danger,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final c in conflicts)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.dangerContainer,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.danger),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Thao tác ${c['action']} bị xung đột',
                                style: AppTypography.cardTitle.copyWith(
                                  color: AppColors.danger,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                (c['conflictReason'] ?? c['message'] ?? '')
                                    .toString(),
                                style: AppTypography.body,
                              ),
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed: () => reliefRepository
                                      .dismissRescueConflict(c['id'].toString()),
                                  child: const Text('Đã xem & gỡ thông báo'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],

                    // Thao tác đang chờ mạng
                    if (outbox.isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Thao tác chờ đồng bộ (${outbox.length})',
                            style: AppTypography.sectionTitle,
                          ),
                          TextButton.icon(
                            onPressed: _syncingOutbox ? null : _syncNow,
                            icon: const Icon(Icons.sync),
                            label: const Text('Đồng bộ ngay'),
                          ),
                        ],
                      ),
                      for (final op in outbox)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            '• #${op['seq']} • ${op['command']?['action']} (${op['taskId']})',
                            style: AppTypography.secondary,
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],

                    // Danh sách nhiệm vụ ngoại tuyến
                    Text(
                      'Nhiệm vụ đã lưu ngoại tuyến (${tasks.length})',
                      style: AppTypography.sectionTitle,
                    ),
                    const SizedBox(height: 8),
                    if (tasks.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Text(
                          'Chưa có nhiệm vụ được lưu ngoại tuyến. Bấm nút tải gói khi còn mạng để chuẩn bị vào vùng mất sóng.',
                          style: AppTypography.secondary,
                        ),
                      ),
                    for (final item in tasks)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Material(
                          color: AppColors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color:
                                  (item['isEmergency'] == true ||
                                      item['data']?['isEmergency'] == true)
                                  ? const Color(0xFFDC2626)
                                  : AppColors.borderSubtle,
                              width:
                                  (item['isEmergency'] == true ||
                                      item['data']?['isEmergency'] == true)
                                  ? 1.5
                                  : 1.0,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _openTaskDetail(item),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (item['isEmergency'] == true ||
                                      item['data']?['isEmergency'] == true) ...[
                                    Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFDC2626),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        'SOS KHẨN CẤP',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                  Text(
                                    '${item['urgency']} • ${item['people']} người • ${(statuses[item['status']] ?? item['status'] ?? '')}',
                                    style: AppTypography.cardTitle,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${item['contact']?['name'] ?? ''} • SĐT: ${item['contact']?['phone'] ?? ''}',
                                    style: AppTypography.bodyMedium,
                                  ),
                                  Text(
                                    (item['data']?['address'] ??
                                            item['region'] ??
                                            '')
                                        .toString(),
                                    style: AppTypography.secondary,
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () => _openTaskDetail(item),
                                        icon: const Icon(
                                          Icons.info_outline,
                                          size: 18,
                                        ),
                                        label: const Text('Xem chi tiết'),
                                      ),
                                      if (item['status'] == 'accepted')
                                        OutlinedButton(
                                          onPressed: () =>
                                              _enqueueOfflineProgress(
                                                item,
                                                'travelling',
                                              ),
                                          child: const Text('Đang di chuyển'),
                                        ),
                                      if (item['status'] == 'travelling')
                                        OutlinedButton(
                                          onPressed: () =>
                                              _enqueueOfflineProgress(
                                                item,
                                                'arrived',
                                              ),
                                          child: const Text('Đã đến nơi'),
                                        ),
                                      TextButton.icon(
                                        onPressed: () =>
                                            _openNavigation(task: item),
                                        icon: const Icon(
                                          Icons.navigation,
                                          size: 18,
                                        ),
                                        label: const Text('Chỉ đường'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),

                    // Tải bản đồ ngoại tuyến 34 tỉnh/TP qua MapLibre OfflineRegion (US-078)
                    Text(
                      'Bản đồ ngoại tuyến 34 tỉnh/TP',
                      style: AppTypography.sectionTitle,
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _selectedProvince,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Chọn tỉnh/thành phố cần tải',
                      ),
                      items: vietnamProvinces
                          .map(
                            (p) => DropdownMenuItem(
                              value: p,
                              child: Text(p, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: _downloadingProvince != null
                          ? null
                          : (v) {
                              if (v != null) {
                                setState(() => _selectedProvince = v);
                              }
                            },
                    ),
                    if (_downloadingProvince != null) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: _downloadProgress),
                      const SizedBox(height: 4),
                      Text(
                        'Đang tải $_downloadingProvince... ${(_downloadProgress * 100).round()}%',
                        style: AppTypography.secondary.copyWith(fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 8),
                    AppButton(
                      text: _downloadingProvince != null
                          ? 'Đang tải $_downloadingProvince (${(_downloadProgress * 100).round()}%)...'
                          : 'Tải gói bản đồ tỉnh đã chọn',
                      icon: Icons.map_outlined,
                      variant: AppButtonVariant.secondary,
                      isLoading: _downloadingProvince != null,
                      onPressed: _downloadingProvince != null
                          ? null
                          : _downloadSelectedPack,
                    ),
                    const SizedBox(height: 10),
                    for (final pack in _downloadedPacks)
                      Material(
                        color: AppColors.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: AppColors.borderSubtle),
                        ),
                        child: ListTile(
                          leading: const Icon(
                            Icons.offline_pin_outlined,
                            color: AppColors.primary,
                          ),
                          title: Text(
                            pack.province.isNotEmpty
                                ? pack.province
                                : pack.filename,
                          ),
                          subtitle: Text(
                            pack.sizeBytes >= 1024 * 1024
                                ? '${(pack.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
                                : '${(pack.sizeBytes / 1024).toStringAsFixed(1)} KB',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Xem bản đồ đã tải',
                                icon: const Icon(Icons.visibility_outlined),
                                onPressed: () => _previewDownloadedPack(pack),
                              ),
                              IconButton(
                                tooltip: 'Xóa gói bản đồ',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _deletePack(pack.filename),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: AppButton(
                text: 'Mở bản đồ dẫn đường',
                icon: Icons.navigation,
                onPressed: () => _openNavigation(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      children: [
        Text(value, style: AppTypography.cardTitle.copyWith(fontSize: 18)),
        Text(label, style: AppTypography.secondary.copyWith(fontSize: 12)),
      ],
    );
  }
}
