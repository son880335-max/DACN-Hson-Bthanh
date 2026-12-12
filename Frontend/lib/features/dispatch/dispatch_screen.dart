import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/data/api_client.dart';
import '../../core/data/relief_repository.dart';
import '../../core/data/request_draft.dart';
import '../../core/data/request_presentation.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/evidence_preview.dart';
import '../../core/widgets/notices_dialog.dart';
import '../../core/widgets/pagination_bar.dart';
import '../../core/widgets/permission_helper.dart';
import '../citizen/screens/c08_request_detail_waiting_screen.dart';
import '../citizen/screens/c10_track_rescue_screen.dart';
import '../rescue/screens/r13_rescue_navigation_route_screen.dart';
import '../rescue/widgets/hazard_report_sheet.dart';

const statuses = {
  'waiting': 'Chờ tiếp nhận',
  'accepted': 'Đã tiếp nhận',
  'travelling': 'Đang di chuyển',
  'arrived': 'Đã đến nơi',
  'completed': 'Đã hoàn thành',
  'cancelled': 'Đã hủy',
  'invalid': 'Không hợp lệ',
};

class DispatchScreen extends StatefulWidget {
  const DispatchScreen(this.mode, {super.key});
  final String mode;

  @override
  State<DispatchScreen> createState() => _DispatchScreenState();
}

class _DispatchScreenState extends State<DispatchScreen> {
  final _scrollCtrl = ScrollController();
  final search = TextEditingController();
  final items = <Json>[];
  late final String _currentMode = widget.mode;
  String? cursor, error, status, type, urgency;
  String appliedSearch = '';
  Position? position;
  double? radius;
  bool loading = false, locating = false, _offlineFallback = false, _syncingOutbox = false;
  int generation = 0;
  int currentPage = 1;
  Timer? timer;

  bool get waiting => _currentMode == 'waiting';
  bool get admin => _currentMode == 'admin';
  bool get citizen => _currentMode == 'mine';
  bool get isAssigned => _currentMode == 'assigned';
  bool get isHistory => _currentMode == 'history';
  bool get isRescueAssignedOrHistory => isAssigned || isHistory;

  @override
  void initState() {
    super.initState();
    reliefRepository.addListener(_onRepoChanged);
    unawaited(load());
    timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!loading &&
          currentPage == 1 &&
          items.length <= kAppPageSize &&
          mounted &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        unawaited(load(quiet: true));
      }
    });
  }

  void _onRepoChanged() {
    if (!mounted) return;
    if (_offlineFallback && isAssigned) {
      setState(() {
        items
          ..clear()
          ..addAll(reliefRepository.rescueOfflineTasks);
      });
    } else if (_offlineFallback && isHistory) {
      setState(() {
        items
          ..clear()
          ..addAll(reliefRepository.rescueOfflineHistory);
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    reliefRepository.removeListener(_onRepoChanged);
    timer?.cancel();
    _scrollCtrl.dispose();
    search.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  Future<void> load({bool more = false, bool quiet = false}) async {
    if (more && (loading || cursor == null)) return;
    final stamp = ++generation;
    if (!quiet) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    final params = <String, String>{
      'mode': _currentMode,
      if (more) 'before': cursor!,
      if (admin && appliedSearch.isNotEmpty) 'search': appliedSearch,
      if (status != null) 'status': status!,
      if (type != null) 'type': type!,
      if (urgency != null) 'urgency': urgency!,
      if (position != null) 'lat': '${position!.latitude}',
      if (position != null) 'lon': '${position!.longitude}',
      if (radius != null) 'km': '$radius',
    };
    try {
      final result = await reliefRepository.api.json(
        'GET',
        '/dispatch?${Uri(queryParameters: params).query}',
      );
      if (!mounted || stamp != generation) return;
      final fetched = (result['items'] as List).cast<Json>();
      if (isHistory && !more) {
        unawaited(reliefRepository.cacheRescueHistory(fetched));
      }
      setState(() {
        _offlineFallback = false;
        if (!more) {
          items.clear();
          currentPage = 1;
        }
        if (isAssigned && !more) {
          final fetchedIds = fetched.map((e) => e['id'].toString()).toSet();
          final localPending = reliefRepository.rescueOfflineTasks
              .where(
                (t) =>
                    t['_pendingSync'] == true &&
                    !fetchedIds.contains(t['id'].toString()),
              )
              .toList();
          items.addAll(localPending);
        }
        if (isHistory && !more) {
          final fetchedIds = fetched.map((e) => e['id'].toString()).toSet();
          final localDone = reliefRepository.rescueOfflineHistory
              .where(
                (t) =>
                    t['_pendingSync'] == true &&
                    !fetchedIds.contains(t['id'].toString()),
              )
              .toList();
          items.addAll(localDone);
        }
        items.addAll(fetched);
        cursor = result['nextCursor'] as String?;
        error = null;
      });
    } catch (exception) {
      if (mounted && stamp == generation) {
        final isRetryable =
            exception is! ApiFailure || exception.retryable;
        if (isRetryable && isAssigned) {
          setState(() {
            _offlineFallback = true;
            currentPage = 1;
            items
              ..clear()
              ..addAll(reliefRepository.rescueOfflineTasks);
            cursor = null;
            error = null;
          });
        } else if (isRetryable && isHistory) {
          setState(() {
            _offlineFallback = true;
            currentPage = 1;
            items
              ..clear()
              ..addAll(reliefRepository.rescueOfflineHistory);
            cursor = null;
            error = null;
          });
        } else {
          setState(() {
            if (exception is ApiFailure &&
                [401, 403].contains(exception.status)) {
              items.clear();
              cursor = null;
            }
            error = exception is ApiFailure
                ? exception.message
                : 'Không tải được danh sách.';
          });
        }
      }
    } finally {
      if (mounted && stamp == generation) setState(() => loading = false);
    }
  }

  Future<void> locate() async {
    setState(() => locating = true);
    try {
      final outcome = await PermissionHelper.ensureLocationPermission(
        context,
        rationale:
            'Ứng dụng cần vị trí GPS để lọc và sắp xếp các yêu cầu cứu trợ gần đội của bạn nhất.',
      );
      if (outcome != PermissionOutcome.granted) {
        if (mounted && outcome == PermissionOutcome.denied) {
          message(
            context,
            'Chưa có quyền vị trí. Bạn vẫn có thể lọc theo nhu cầu.',
          );
        }
        return;
      }
      final value = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      setState(() => position = value);
      await load();
    } catch (exception) {
      if (mounted) {
        message(
          context,
          exception is ApiFailure
              ? exception.message
              : 'Chưa lấy được vị trí. Hãy thử lại.',
        );
      }
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  Future<void> open(Json item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DispatchDetail(
          item: item,
          mode: _currentMode,
          initialOfflineData:
              (_offlineFallback || item['_pendingSync'] == true) ? item : null,
          onConflict: () => unawaited(load()),
        ),
      ),
    );
    if (mounted) await load();
  }

  Future<void> _callItem(Json item) async {
    String phone = (item['contact']?['phone'] ?? '').toString().trim();
    if (phone.isEmpty && !_offlineFallback) {
      try {
        final detail = await reliefRepository.dispatchDetail(item['id'].toString());
        phone = (detail['contact']?['phone'] ?? '').toString().trim();
      } catch (_) {
        final cached = await reliefRepository.cachedRescueTask(item['id'].toString());
        phone = (cached?['contact']?['phone'] ?? '').toString().trim();
      }
    }
    if (phone.isEmpty) {
      if (mounted) message(context, 'Chưa có số điện thoại liên hệ.');
      return;
    }
    final uri = Uri(scheme: 'tel', path: phone);
    try {
      final launched = await launchUrl(uri);
      if (!launched && mounted) {
        message(context, 'Số liên hệ: $phone');
      }
    } catch (_) {
      if (mounted) message(context, 'Số liên hệ: $phone');
    }
  }

  void _navigateItem(Json item) {
    final loc = item['location'] as Map?;
    final data = item['data'] as Map?;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => R13RescueNavigationRouteScreen(
          taskId: item['id']?.toString() ?? '',
          address: (data?['address'] ?? item['region'] ?? '').toString(),
          targetLat: (loc?['latitude'] as num?)?.toDouble(),
          targetLon: (loc?['longitude'] as num?)?.toDouble(),
          province: reliefRepository.cachedMyTeam?['province']?.toString(),
        ),
      ),
    );
  }

  Future<void> _completeItemQuick(Json item) async {
    final result = await showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CompleteTaskSheet(
        defaultPeople: (item['people'] as num?)?.toInt(),
      ),
    );
    if (result == null || !mounted) return;
    final localPhotos = (result.remove('_localPhotos') as List<Uint8List>?) ?? const <Uint8List>[];
    final id = item['id'].toString();
    final rev = (item['revision'] as num?)?.toInt() ?? 1;
    try {
      final res = await reliefRepository.queueRescueAction(
        id,
        rev,
        {'action': 'complete', ...result},
        localPhotos: localPhotos,
        taskSnapshot: item,
      );
      if (!mounted) return;
      final queued = res['queued'] == true;
      message(
        context,
        queued
            ? 'Đã lưu hoàn thành nhiệm vụ (chờ đồng bộ).'
            : 'Đã hoàn thành nhiệm vụ.',
      );
      await load();
    } on ApiFailure catch (e) {
      if (mounted) message(context, e.message);
    }
  }

  Future<void> _syncPendingOutbox() async {
    if (_syncingOutbox) return;
    setState(() => _syncingOutbox = true);
    try {
      await reliefRepository.flushRescueOutbox();
      if (!mounted) return;
      message(context, 'Đã đồng bộ dữ liệu.');
      await load();
    } on ApiFailure catch (e) {
      if (mounted) message(context, e.message);
    } finally {
      if (mounted) setState(() => _syncingOutbox = false);
    }
  }

  String _outboxLabel(Json op) {
    final action = (op['command']?['action'] ?? '').toString();
    final taskLabel = (op['taskLabel'] ?? '').toString();
    final suffix = taskLabel.isNotEmpty ? ': $taskLabel' : '';
    return switch (action) {
      'claim' => 'Nhận nhiệm vụ$suffix',
      'complete' => 'Hoàn thành nhiệm vụ$suffix',
      'return' => 'Trả nhiệm vụ$suffix',
      'progress' => 'Cập nhật tiến độ$suffix',
      _ => 'Cập nhật nhiệm vụ$suffix',
    };
  }

  Widget filter(
    String label,
    String? value,
    Iterable<String> values,
    ValueChanged<String?> change, {
    Map<String, String> labels = const {},
  }) => DropdownButtonFormField<String>(
    initialValue: value ?? '',
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      const DropdownMenuItem(
        value: '',
        child: Text('Tất cả', overflow: TextOverflow.ellipsis),
      ),
      for (final option in values)
        DropdownMenuItem(
          value: option,
          child: Text(
            labels[option] ?? option,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (value) {
      setState(() => change(value == '' ? null : value));
      unawaited(load());
    },
  );

  @override
  Widget build(BuildContext context) {
    final title = switch (_currentMode) {
      'mine' => 'Yêu cầu của tôi',
      'admin' => 'Điều phối yêu cầu',
      'waiting' => 'Nhiệm vụ chờ nhận',
      'history' => 'Đã xử lý',
      _ => 'Đang xử lý',
    };
    final activeTypes = reliefRepository.reliefTypes;
    final activeUrgencies = reliefRepository.urgencyLevels;
    final safeType = type != null && activeTypes.contains(type) ? type : null;
    final safeUrgency = urgency != null && activeUrgencies.contains(urgency)
        ? urgency
        : null;
    final pendingOps = reliefRepository.rescueOutbox;
    final pendingHazards = reliefRepository.pendingHazardReports;
    final totalPending = pendingOps.length + pendingHazards.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        automaticallyImplyLeading: citizen,
        actions: [
          if (citizen || admin || isRescueAssignedOrHistory)
            IconButton(
              tooltip: 'Thông báo',
              onPressed: () => showNotices(context),
              icon: const Icon(Icons.notifications_outlined),
            ),
          if (citizen)
            IconButton(
              tooltip: 'Hướng dẫn cứu trợ',
              onPressed: () => showDispatchGuide(context),
              icon: const Icon(Icons.help_outline),
            ),
          IconButton(
            tooltip: 'Tải lại',
            onPressed: loading ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: isAssigned
          ? FloatingActionButton.extended(
              heroTag: 'fab_hazard_assigned',
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              onPressed: () async {
                final reported = await showHazardReportSheet(
                  context,
                  initialProvince:
                      reliefRepository.cachedMyTeam?['province']?.toString(),
                );
                if (reported && mounted) setState(() {});
              },
              icon: const Icon(Icons.warning_amber_rounded),
              label: const Text('Báo nguy hiểm'),
            )
          : null,
      body: SafeArea(
        child: ListView(
          controller: _scrollCtrl,
          padding: EdgeInsets.fromLTRB(16, 14, 16, isAssigned ? 90 : 20),
          children: [
            if (_offlineFallback && isRescueAssignedOrHistory) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.warningContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.warningBorder),
                ),
                child: Text(
                  isAssigned
                      ? 'Chế độ ngoại tuyến — Đang hiển thị nhiệm vụ lưu trên thiết bị.'
                      : 'Chế độ ngoại tuyến — Đang hiển thị lịch sử lưu trên thiết bị.',
                  style: AppTypography.bodyMedium.copyWith(
                    color: AppColors.warning,
                  ),
                ),
              ),
            ],
            if (isAssigned && totalPending > 0) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Chờ đồng bộ ($totalPending)',
                          style: AppTypography.cardTitle,
                        ),
                        TextButton.icon(
                          onPressed: _syncingOutbox ? null : _syncPendingOutbox,
                          icon: const Icon(Icons.sync, size: 18),
                          label: const Text('Đồng bộ ngay'),
                        ),
                      ],
                    ),
                    for (final op in pendingOps)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• ${_outboxLabel(op)}',
                          style: AppTypography.secondary,
                        ),
                      ),
                    for (final h in pendingHazards)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• Báo khu vực nguy hiểm (${(h['photosBase64'] as List? ?? []).length} ảnh)',
                          style: AppTypography.secondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (citizen) ...[
              const Text('Lịch sử yêu cầu đã gửi'),
              const SizedBox(height: 8),
            ],
            if (admin) ...[
              TextField(
                controller: search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Mã yêu cầu hoặc khu vực',
                  suffixIcon: IconButton(
                    tooltip: 'Tìm kiếm',
                    icon: const Icon(Icons.search),
                    onPressed: applySearch,
                  ),
                ),
                onSubmitted: (_) => applySearch(),
              ),
              const SizedBox(height: 12),
            ],
            if (admin || citizen) ...[
              filter(
                'Trạng thái',
                status,
                statuses.keys,
                (value) => status = value,
                labels: statuses,
              ),
              const SizedBox(height: 12),
            ],
            if (waiting) ...[
              filter(
                'Loại hỗ trợ',
                safeType,
                activeTypes,
                (value) => type = value,
              ),
              const SizedBox(height: 12),
              filter(
                'Mức khẩn cấp',
                safeUrgency,
                activeUrgencies,
                (value) => urgency = value,
              ),
              const SizedBox(height: 12),
              if (position != null) ...[
                filter('Phạm vi (km)', radius?.toInt().toString(), [
                  '1',
                  '3',
                  '5',
                  '10',
                  '20',
                  '50',
                ], (value) => radius = double.tryParse(value ?? '')),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: locating ? null : locate,
                icon: const Icon(Icons.my_location),
                label: Text(
                  locating
                      ? 'Đang lấy vị trí…'
                      : position == null
                      ? 'Bật lọc khoảng cách'
                      : 'Cập nhật vị trí đội',
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (loading) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: loading ? null : () => load(),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
            if (!loading && error == null && items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('Không có yêu cầu phù hợp.'),
              ),
            ...() {
              final safePage = clampPage(currentPage, items.length);
              final pageItems = paginateSlice(items, safePage);
              return [
                for (final item in pageItems)
                  Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side:
                      (item['isEmergency'] == true ||
                          item['data']?['isEmergency'] == true)
                      ? const BorderSide(color: Color(0xFFDC2626), width: 1.5)
                      : BorderSide.none,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (item['isEmergency'] == true ||
                          item['data']?['isEmergency'] == true)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDC2626),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.sos, size: 14, color: Colors.white),
                                SizedBox(width: 4),
                                Text(
                                  'SOS KHẨN CẤP',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Text(
                        '${item['urgency']} · ${item['people']} người',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(((item['types'] as List?) ?? const []).join(', ')),
                      if (!waiting)
                        Text(statuses[item['status']] ?? 'Chưa rõ trạng thái'),
                      if (item['linked'] == true)
                        const Text('Theo dõi qua yêu cầu chính'),
                      if (item['completedAt'] != null)
                        Text(
                          'Hoàn thành: ${formatTimestamp(item['completedAt']?.toString())}'
                          '${item['peopleReached'] != null ? ' • Đã tiếp cận: ${item['peopleReached']} người' : ''}',
                        ),
                      if (item['region'] case final String region
                          when region.isNotEmpty)
                        Text(region),
                      if (item['teamName'] case final String team)
                        Text('Đội phụ trách: $team'),
                      if (waiting && item['distanceKm'] != null)
                        Text('Khoảng ${item['distanceKm']} km'),
                      Text(
                        'Mã: ${item['id']}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      if (isAssigned)
                        Row(
                          children: [
                            OutlinedButton(
                              onPressed: () => _callItem(item),
                              child: const Text('Gọi'),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => _navigateItem(item),
                              child: const Text('Chỉ đường'),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.success,
                                ),
                                onPressed: () => _completeItemQuick(item),
                                child: const Text('Hoàn thành'),
                              ),
                            ),
                          ],
                        )
                      else
                        OutlinedButton(
                          style: dispatchOutline,
                          onPressed: () => open(item),
                          child: Text(
                            waiting ? 'Xem và nhận nhiệm vụ' : 'Xem chi tiết',
                          ),
                        ),
                      if (isAssigned)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => open(item),
                            child: const Text('Xem chi tiết'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
                PaginationBar(
                  currentPage: safePage,
                  currentCount: pageItems.length,
                  hasPrevious: safePage > 1,
                  hasNext: hasNextPagedItem(
                    safePage,
                    items.length,
                    hasRemoteMore: !_offlineFallback && cursor != null,
                  ),
                  loading: loading,
                  onPrevious: () {
                    setState(() => currentPage = safePage - 1);
                    _scrollToTop();
                  },
                  onNext: () async {
                    if (safePage * kAppPageSize < items.length) {
                      setState(() => currentPage = safePage + 1);
                      _scrollToTop();
                      return;
                    }
                    if (!_offlineFallback && cursor != null) {
                      await load(more: true);
                      if (mounted && safePage * kAppPageSize < items.length) {
                        setState(() => currentPage = safePage + 1);
                        _scrollToTop();
                      }
                    }
                  },
                ),
              ];
            }(),
          ],
        ),
      ),
    );
  }

  void applySearch() {
    appliedSearch = search.text.trim();
    unawaited(load());
  }
}

class DispatchDetail extends StatefulWidget {
  const DispatchDetail({
    super.key,
    required this.item,
    required this.mode,
    this.onConflict,
    this.initialOfflineData,
  });
  final Json item;
  final String mode;
  final VoidCallback? onConflict;
  final Json? initialOfflineData;

  @override
  State<DispatchDetail> createState() => _DispatchDetailState();
}

class _DispatchDetailState extends State<DispatchDetail> {
  Json? current;
  Json? pending;
  String? error;
  bool busy = false;
  bool get waiting => widget.mode == 'waiting';
  bool get admin => widget.mode == 'admin';
  bool get citizen => widget.mode == 'mine';
  String get id => widget.item['id'] as String;

  @override
  void initState() {
    super.initState();
    if (widget.initialOfflineData != null) {
      current = {
        ...Map<String, dynamic>.from(widget.initialOfflineData!),
        'cached': true,
      };
    } else if (!waiting &&
        widget.item['data'] is Map &&
        widget.item['contact'] is Map) {
      current = {
        ...Map<String, dynamic>.from(widget.item),
        'cached': true,
      };
    }
    if (!waiting) unawaited(read());
  }

  Future<void> read() async {
    try {
      final response = await reliefRepository.api.json('GET', '/dispatch/$id');
      if (mounted) {
        setState(() {
          current = response;
          error = null;
        });
      }
    } catch (exception) {
      final isRetryable = exception is! ApiFailure || exception.retryable;
      if (isRetryable) {
        final offlineCopy =
            await reliefRepository.cachedRescueTask(id) ??
            widget.initialOfflineData ??
            (widget.item['data'] is Map ? widget.item : null);
        if (offlineCopy != null && mounted) {
          setState(() {
            current = {
              ...Map<String, dynamic>.from(offlineCopy),
              'cached': true,
            };
            error =
                'Đang xem bản lưu ngoại tuyến (dữ liệu liên hệ tự động xóa sau 24 giờ).';
          });
          return;
        }
      }
      if (mounted) {
        setState(() {
          current = null;
          error = exception is ApiFailure
              ? exception.message
              : 'Không tải được chi tiết.';
        });
      }
    }
  }

  Future<void> send(Json action) async {
    if (busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          action['action'] == 'claim'
              ? 'Nhận nhiệm vụ này?'
              : 'Xác nhận cập nhật nhiệm vụ',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Quay lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xác nhận'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    pending = {
      'operationId': const Uuid().v4(),
      'revision': (current ?? widget.item)['revision'],
      'command': action,
    };
    await submit();
  }

  Future<void> submit() async {
    setState(() => busy = true);
    try {
      final command = pending!['command'] as Json;
      final isRescueQueueable = !admin &&
          !citizen &&
          (command['action'] == 'progress' ||
              command['action'] == 'return' ||
              command['action'] == 'complete');
      final Json response;
      if (isRescueQueueable) {
        final rev = (pending!['revision'] as num?)?.toInt() ?? 1;
        final localPhotos =
            (pending!['_localPhotos'] as List<Uint8List>?) ?? const <Uint8List>[];
        response = await reliefRepository.queueRescueAction(
          id,
          rev,
          command,
          localPhotos: localPhotos,
          taskSnapshot: current ?? widget.item,
        );
      } else {
        response = await reliefRepository.api.json(
          'POST',
          '/dispatch/$id/actions',
          body: pending,
        );
      }
      if (!mounted) return;
      setState(() => pending = null);
      if (response['queued'] == true) {
        message(
          context,
          'Đang ngoại tuyến: đã lưu tạm để tự gửi khi có mạng.',
        );
        if (command['action'] == 'return' || command['action'] == 'complete') {
          Navigator.pop(context);
        } else {
          final updated = await reliefRepository.cachedRescueTask(id);
          if (mounted) {
            setState(() {
              current = updated != null
                  ? {...updated, 'cached': true}
                  : {
                      ...?current,
                      'status': command['progress'] ?? current?['status'],
                      'revision':
                          (((current ?? widget.item)['revision'] as num?)
                                  ?.toInt() ??
                              1) +
                          1,
                    };
            });
          }
        }
        return;
      }
      if (command['action'] == 'claim') {
        await read();
        if (mounted && current != null) {
          message(
            context,
            'Đã tiếp nhận nhiệm vụ cho đội ${response['teamName']}.',
          );
        }
      } else if (command['action'] == 'return') {
        await reliefRepository.removeRescueTaskPii(id);
        if (!mounted) return;
        message(context, 'Đã trả nhiệm vụ về chờ và xóa thông tin liên hệ trên máy.');
        Navigator.pop(context);
      } else if (command['action'] == 'complete') {
        await reliefRepository.removeRescueTaskPii(id);
        if (!mounted) return;
        await read();
        if (mounted) message(context, 'Đã hoàn thành nhiệm vụ cứu trợ.');
      } else {
        await read();
        if (mounted) message(context, 'Đã cập nhật nhiệm vụ.');
      }
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      message(context, failure.message);
      if ({'TASK_TAKEN', 'STALE_TASK', 'TASK_UNAVAILABLE', 'RATE_LIMITED'}.contains(failure.code)) {
        widget.onConflict?.call();
        setState(() => pending = null);
        if (waiting && current == null) {
          Navigator.pop(context);
        } else {
          await read();
        }
        return;
      }
      if (!failure.retryable) {
        setState(() => pending = null);
        if (waiting && current == null) {
          Navigator.pop(context);
        } else {
          await read();
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> assign() async {
    try {
      final response = await reliefRepository.api.json(
        'GET',
        '/dispatch/teams',
      );
      if (!mounted) return;
      final teams = (response['items'] as List).cast<Json>();
      final selected = await showDialog<Json>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('Chọn đội đủ điều kiện'),
          children: [
            if (teams.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('Chưa có đội đủ điều kiện.'),
              ),
            for (final team in teams)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, team),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(team['name'] as String),
                ),
              ),
          ],
        ),
      );
      if (selected != null && mounted) {
        await withReason('assign', {'teamId': selected['id']});
      }
    } on ApiFailure catch (failure) {
      if (mounted) message(context, failure.message);
    }
  }

  Future<void> withReason(String action, [Json fields = const {}]) async {
    final result = await showDialog<Json>(
      context: context,
      builder: (_) => _ReasonForm(
        link: action == 'link',
        isReturn: action == 'return',
      ),
    );
    if (result != null && mounted) {
      await send({'action': action, ...fields, ...result});
    }
  }

  Future<void> _completeTask() async {
    final result = await showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _CompleteTaskSheet(
        defaultPeople: ((current ?? widget.item)['people'] as num?)?.toInt(),
      ),
    );
    if (result == null || !mounted) return;
    final localPhotos =
        (result.remove('_localPhotos') as List<Uint8List>?) ?? const <Uint8List>[];
    pending = {
      'operationId': const Uuid().v4(),
      'revision': (current ?? widget.item)['revision'],
      'command': {'action': 'complete', ...result},
      if (localPhotos.isNotEmpty) '_localPhotos': localPhotos,
    };
    await submit();
  }

  Future<void> _callCitizen(String rawPhone) async {
    final cleaned = rawPhone.replaceAll(RegExp(r'[^+\d]'), '');
    if (cleaned.length < 8) return;
    final uri = Uri(scheme: 'tel', path: cleaned);
    try {
      await launchUrl(uri);
    } catch (_) {
      if (mounted) message(context, 'Không mở được ứng dụng gọi điện.');
    }
  }

  int _stepForStatus(String? s) => switch (s) {
    'accepted' => 0,
    'travelling' => 1,
    'arrived' => 2,
    'completed' => 3,
    _ => -1,
  };

  Color _statusColor(String? s) => switch (s) {
    'completed' => AppColors.success,
    'arrived' || 'travelling' || 'accepted' => AppColors.primary,
    'cancelled' || 'invalid' => AppColors.danger,
    _ => const Color(0xFFD97706),
  };

  Widget _sectionCard({
    required String title,
    required IconData icon,
    Color iconColor = AppColors.primary,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.cardTitle.copyWith(fontSize: 16),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: AppTypography.body.copyWith(fontSize: 15, height: 1.4),
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  TextSpan(text: value),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = current ?? widget.item;
    final data = (current?['data'] as Map?) != null
        ? Map<String, dynamic>.from(current!['data'] as Map)
        : <String, dynamic>{};
    final contact = (current?['contact'] as Map?) != null
        ? Map<String, dynamic>.from(current!['contact'] as Map)
        : <String, dynamic>{};
    final status = item['status'] as String?;
    final typesList =
        ((item['types'] as List?) ?? (data['types'] as List?) ?? const []);
    final isEmergency =
        item['isEmergency'] == true || data['isEmergency'] == true;
    final urgency = (item['urgency'] ?? data['urgency'] ?? '').toString();
    final people = (item['people'] ?? data['people'] ?? 1);
    final legalBasis =
        (item['legalBasis'] ?? data['legalBasis'] ?? '').toString();
    final enabled = !busy && pending == null;
    final active = [
      'waiting',
      'accepted',
      'travelling',
      'arrived',
    ].contains(status);
    final overview = waiting && current == null;
    final statusColor = _statusColor(status);
    final progressStep = _stepForStatus(status);
    final phoneStr = (contact['phone'] ?? '').toString().trim();
    final canCall = phoneStr.isNotEmpty && !phoneStr.startsWith('[');

    final elderly = (data['elderly'] as num?)?.toInt() ?? 0;
    final children = (data['children'] as num?)?.toInt() ?? 0;
    final disabled = (data['disabled'] as num?)?.toInt() ?? 0;
    final special = (data['special'] as num?)?.toInt() ?? 0;
    final vulnerableChips = <String>[
      if (elderly > 0) 'Người cao tuổi: $elderly',
      if (children > 0) 'Trẻ em: $children',
      if (disabled > 0) 'Người khuyết tật: $disabled',
      if (special > 0) 'Chăm sóc đặc biệt: $special',
    ];

    final showStickyRescueBar =
        overview || (current != null && !admin && !citizen && active);

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        title: Text(overview ? 'Tóm tắt nhiệm vụ' : 'Chi tiết yêu cầu'),
        actions: [
          if (!overview)
            IconButton(
              tooltip: 'Tải lại chi tiết',
              onPressed: busy ? null : read,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      bottomNavigationBar: showStickyRescueBar
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(
                    top: BorderSide(color: AppColors.borderSubtle),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (overview)
                      FilledButton.icon(
                        style: dispatchPrimary.copyWith(
                          backgroundColor: const WidgetStatePropertyAll(
                            AppColors.primary,
                          ),
                        ),
                        onPressed:
                            enabled ? () => send({'action': 'claim'}) : null,
                        icon: const Icon(Icons.handshake_outlined),
                        label: const Text('Nhận nhiệm vụ'),
                      )
                    else if (status == 'accepted' ||
                        status == 'travelling' ||
                        status == 'arrived')
                      FilledButton.icon(
                        style: dispatchPrimary.copyWith(
                          backgroundColor: const WidgetStatePropertyAll(
                            AppColors.success,
                          ),
                        ),
                        onPressed: enabled ? _completeTask : null,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('Hoàn thành nhiệm vụ'),
                      ),
                    if (!overview) ...[
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: enabled ? () => withReason('return') : null,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.danger,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Trả nhiệm vụ về chờ'),
                      ),
                    ],
                  ],
                ),
              ),
            )
          : null,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          children: [
            if (busy)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: LinearProgressIndicator(),
              ),
            if (error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.warningContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.warningBorder),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(error!, style: AppTypography.secondary),
                    ),
                    if (!overview)
                      TextButton(
                        onPressed: read,
                        child: const Text('Tải lại chi tiết'),
                      ),
                  ],
                ),
              ),
            if (pending != null && !busy)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton.icon(
                  onPressed: submit,
                  icon: const Icon(Icons.sync),
                  label: const Text('Thử lại cùng thao tác'),
                ),
              ),

            // 1. Header trạng thái & tiến độ
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isEmergency
                    ? const Color(0xFFFFF5F5)
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isEmergency
                      ? const Color(0xFFFCA5A5)
                      : AppColors.borderSubtle,
                  width: isEmergency ? 1.4 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isEmergency)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDC2626),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.sos, size: 15, color: Colors.white),
                              SizedBox(width: 5),
                              Text(
                                'SOS KHẨN CẤP',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          statuses[status] ?? '',
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (urgency.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: urgency == 'Khẩn cấp'
                                ? AppColors.dangerContainer
                                : AppColors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            urgency,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: urgency == 'Khẩn cấp'
                                  ? AppColors.danger
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          'Mã yêu cầu: ${shortRequestId(id)}',
                          style: AppTypography.secondary.copyWith(fontSize: 13),
                        ),
                      ),
                      if (item['teamName'] != null)
                        Flexible(
                          child: Text(
                            'Đội: ${item['teamName']}',
                            style: AppTypography.secondaryMedium.copyWith(
                              fontSize: 13,
                              color: AppColors.primaryDark,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                  if (legalBasis == 'vital_interest') ...[
                    const SizedBox(height: 6),
                    Text(
                      'Căn cứ pháp lý: Bảo vệ tính mạng khẩn cấp (Luật BVDLCN 2025)',
                      style: AppTypography.secondary.copyWith(fontSize: 12),
                    ),
                  ],
                  if (item['linked'] == true) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Đây là yêu cầu liên kết. Trạng thái lấy từ yêu cầu chính.',
                      style: AppTypography.secondary.copyWith(fontSize: 12),
                    ),
                  ],
                  if (progressStep >= 0) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        for (var i = 0; i < 4; i++)
                          Expanded(
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Container(
                                        height: 3,
                                        color: i == 0
                                            ? Colors.transparent
                                            : (progressStep >= i
                                                  ? AppColors.primary
                                                  : AppColors.borderSubtle),
                                      ),
                                    ),
                                    CircleAvatar(
                                      radius: 9,
                                      backgroundColor: progressStep >= i
                                          ? AppColors.primary
                                          : AppColors.borderSubtle,
                                      child: Icon(
                                        progressStep >= i
                                            ? Icons.check
                                            : Icons.circle,
                                        size: progressStep >= i ? 11 : 5,
                                        color: Colors.white,
                                      ),
                                    ),
                                    Expanded(
                                      child: Container(
                                        height: 3,
                                        color: i == 3
                                            ? Colors.transparent
                                            : (progressStep > i
                                                  ? AppColors.primary
                                                  : AppColors.borderSubtle),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  const [
                                    'Tiếp nhận',
                                    'Đang đi',
                                    'Đã tới',
                                    'Hoàn thành',
                                  ][i],
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: progressStep >= i
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: progressStep >= i
                                        ? AppColors.primaryDark
                                        : AppColors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // 2. Card Nhu cầu & Đối tượng cần cứu trợ
            _sectionCard(
              title: 'Nhu cầu & Tình trạng',
              icon: Icons.volunteer_activism_outlined,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.groups_outlined,
                        color: AppColors.primaryDark,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          urgency.isNotEmpty
                              ? '$urgency · $people người'
                              : '$people người cần hỗ trợ',
                          style: AppTypography.cardTitle.copyWith(
                            fontSize: 16,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (typesList.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final t in typesList)
                        Chip(
                          label: Text(t.toString()),
                          visualDensity: VisualDensity.compact,
                          backgroundColor: AppColors.surfaceContainerLow,
                        ),
                    ],
                  ),
                ],
                if (vulnerableChips.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Nhóm ưu tiên cần chú ý:',
                    style: AppTypography.secondaryMedium.copyWith(
                      fontSize: 13,
                      color: AppColors.warning,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final c in vulnerableChips)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.warningContainer,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.warningBorder),
                          ),
                          child: Text(
                            c,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.warning,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if ((data['description'] ?? '').toString().trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '${data['description']}',
                    style: AppTypography.body.copyWith(fontSize: 15),
                  ),
                ],
                if ((data['specialNotes'] ?? '').toString().trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _infoRow(
                    Icons.medical_information_outlined,
                    'Ghi chú chăm sóc',
                    '${data['specialNotes']}',
                  ),
                ],
              ],
            ),

            // 3. Card Địa điểm & Liên hệ
            if (data.isNotEmpty)
              _sectionCard(
                title: 'Địa điểm & Liên hệ',
                icon: Icons.location_on_outlined,
                children: [
                  if ((data['address'] ?? '').toString().trim().isNotEmpty)
                    _infoRow(
                      Icons.home_outlined,
                      'Địa chỉ',
                      '${data['address']}',
                    ),
                  if ((data['landmark'] ?? '').toString().trim().isNotEmpty)
                    _infoRow(
                      Icons.signpost_outlined,
                      'Chỉ dẫn',
                      '${data['landmark']}',
                    ),
                  if ((contact['name'] ?? '').toString().trim().isNotEmpty ||
                      phoneStr.isNotEmpty)
                    _infoRow(
                      Icons.person_outline,
                      'Liên hệ',
                      '${contact['name'] ?? ''}${phoneStr.isNotEmpty ? ' · $phoneStr' : ''}',
                    ),
                  if (current?['location'] case final Map location)
                    _infoRow(
                      Icons.gps_fixed,
                      'Tọa độ',
                      '${(location['latitude'] as num?)?.toStringAsFixed(5) ?? location['latitude']}, ${(location['longitude'] as num?)?.toStringAsFixed(5) ?? location['longitude']}',
                    ),
                  if (current != null && !admin && !citizen && active) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        if (canCall) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _callCitizen(phoneStr),
                              icon: const Icon(Icons.call_outlined, size: 18),
                              label: const Text('Gọi điện'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.success,
                                minimumSize: const Size(0, 44),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          flex: canCall ? 2 : 1,
                          child: OutlinedButton.icon(
                            onPressed: () {
                              final loc = current?['location'] as Json?;
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      R13RescueNavigationRouteScreen(
                                        taskId: id,
                                        address:
                                            (data['address'] ?? '').toString(),
                                        targetLat:
                                            (loc?['latitude'] as num?)
                                                ?.toDouble(),
                                        targetLon:
                                            (loc?['longitude'] as num?)
                                                ?.toDouble(),
                                      ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.map_outlined, size: 18),
                            label: const Text('Xem bản đồ & Dẫn đường'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primary,
                              minimumSize: const Size(0, 44),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),

            if (admin &&
                current != null &&
                active &&
                item['linked'] != true &&
                item['verification'] == 'valid')
              _sectionCard(
                title: 'Điều phối quản trị',
                icon: Icons.admin_panel_settings_outlined,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: enabled ? assign : null,
                          child: Text(
                            status == 'waiting' ? 'Phân công' : 'Chuyển đội',
                          ),
                        ),
                      ),
                      if (status == 'waiting') ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                enabled ? () => withReason('link') : null,
                            child: const Text('Liên kết với yêu cầu chính'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),

            // 4. Kết quả cứu trợ & Bằng chứng
            if (current?['outcome'] != null ||
                (current?['completionEvidence'] as List?)?.isNotEmpty == true ||
                (current?['localPhotosBase64'] as List?)?.isNotEmpty == true ||
                current?['feedback'] != null)
              _sectionCard(
                title: 'Kết quả cứu trợ & Ảnh đã chụp',
                icon: Icons.verified_outlined,
                iconColor: AppColors.success,
                children: [
                  if (current?['outcome'] case final Json outcome) ...[
                    if (outcome['completedAt'] != null)
                      _infoRow(
                        Icons.schedule,
                        'Thời gian hoàn thành',
                        formatTimestamp(
                          outcome['completedAt']?.toString(),
                          seconds: true,
                        ),
                      ),
                    if (outcome['peopleReached'] != null)
                      _infoRow(
                        Icons.people_outline,
                        'Số người đã tiếp cận',
                        '${outcome['peopleReached']} người',
                      ),
                    if ((outcome['deliveredItems'] as List? ?? []).isNotEmpty)
                      _infoRow(
                        Icons.inventory_2_outlined,
                        'Hàng đã giao',
                        (outcome['deliveredItems'] as List)
                            .map(
                              (d) =>
                                  '${d['type']} (${d['quantity']} ${d['unit'] ?? 'phần'})',
                            )
                            .join(', '),
                      ),
                    if ((outcome['notes'] ?? '').toString().isNotEmpty)
                      _infoRow(
                        Icons.notes_outlined,
                        'Ghi chú',
                        '${outcome['notes']}',
                      ),
                  ],
                  if ((current?['completionEvidence'] as List? ?? []).isNotEmpty ||
                      (current?['localPhotosBase64'] as List? ?? []).isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final ev
                            in (current?['completionEvidence'] as List? ?? []))
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: RemoteEvidencePreview(
                                  id: ev['id'].toString(),
                                ),
                              ),
                              if (ev['capturedAt'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    formatTimestamp(
                                      ev['capturedAt']?.toString(),
                                    ),
                                    style: AppTypography.secondary.copyWith(
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        for (final b64
                            in (current?['localPhotosBase64'] as List? ?? []))
                          Builder(
                            builder: (_) {
                              final bytes = base64Decode(b64.toString());
                              return InkWell(
                                onTap: () => showDialog<void>(
                                  context: context,
                                  builder: (ctx) => Dialog(
                                    child: InteractiveViewer(
                                      child: Image.memory(bytes),
                                    ),
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    bytes,
                                    width: 80,
                                    height: 80,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                  if (current?['feedback'] case final Json fb) ...[
                    const Divider(height: 20),
                    _infoRow(
                      Icons.rate_review_outlined,
                      'Phản hồi của người dân',
                      '${fb['confirmedReceived'] == true ? 'Đã nhận hỗ trợ' : 'Chưa xác nhận'}${fb['rating'] != null ? ' • ${fb['rating']}/5 sao' : ''}',
                    ),
                    if ((fb['comment'] ?? '').toString().isNotEmpty)
                      _infoRow(
                        Icons.comment_outlined,
                        'Nhận xét',
                        '${fb['comment']}',
                      ),
                  ],
                ],
              ),

            if ((citizen || admin) && current != null)
              _sectionCard(
                title: 'Thao tác nhanh',
                icon: Icons.open_in_new,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            C08RequestDetailWaitingScreen(requestId: id),
                      ),
                    ),
                    child: Text(
                      admin ? 'Hồ sơ xác minh' : 'Nội dung và ảnh đã gửi',
                    ),
                  ),
                  if (citizen) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => C10TrackRescueScreen(requestId: id),
                        ),
                      ),
                      child: const Text('Theo dõi trên bản đồ'),
                    ),
                  ],
                ],
              ),

            // 5. Lịch sử diễn biến
            if ((current?['events'] as List? ?? []).isNotEmpty)
              _sectionCard(
                title: 'Lịch sử diễn biến',
                icon: Icons.timeline,
                children: [
                  for (final event in (current?['events'] as List? ?? []))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            margin: const EdgeInsets.only(top: 5),
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: AppColors.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  eventLabels[event['action']] ??
                                      'Cập nhật nhiệm vụ',
                                  style: AppTypography.bodyMedium.copyWith(
                                    fontSize: 15,
                                  ),
                                ),
                                Text(
                                  formatTimestamp(
                                    event['at']?.toString(),
                                    seconds: true,
                                  ),
                                  style: AppTypography.secondary.copyWith(
                                    fontSize: 12,
                                  ),
                                ),
                                if (event['details']?['reason'] != null)
                                  Text(
                                    'Lý do: ${event['details']['reason']}',
                                    style: AppTypography.secondary.copyWith(
                                      fontSize: 13,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

const eventLabels = {
  'dispatch.accepted': 'Đội đã nhận nhiệm vụ',
  'dispatch.assigned': 'Đã phân công',
  'dispatch.transferred': 'Đã chuyển đội',
  'dispatch.returned': 'Đã trả về chờ',
  'dispatch.travelling': 'Đang di chuyển',
  'dispatch.arrived': 'Đội cứu hộ đã đến nơi',
  'dispatch.linked': 'Đã liên kết yêu cầu',
  'dispatch.completed': 'Đã hoàn thành nhiệm vụ',
};

final dispatchPrimary = FilledButton.styleFrom(minimumSize: const Size(48, 48));
final dispatchOutline = OutlinedButton.styleFrom(
  minimumSize: const Size(48, 48),
);

class _CompleteTaskSheet extends StatefulWidget {
  const _CompleteTaskSheet({this.defaultPeople});
  final int? defaultPeople;

  @override
  State<_CompleteTaskSheet> createState() => _CompleteTaskSheetState();
}

class _CompleteTaskSheetState extends State<_CompleteTaskSheet> {
  final _peopleCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController();
  final _unitCtrl = TextEditingController(text: 'phần');
  final List<Json> _delivered = [];
  final List<({String id, Uint8List bytes})> _photos = [];
  final _picker = ImagePicker();
  String? _selectedType;
  bool _uploadingPhoto = false;
  bool _showDetails = false;

  @override
  void initState() {
    super.initState();
    if (widget.defaultPeople != null) {
      _peopleCtrl.text = '${widget.defaultPeople}';
    }
    if (reliefRepository.reliefTypes.isNotEmpty) {
      _selectedType = reliefRepository.reliefTypes.first;
    }
  }

  @override
  void dispose() {
    _peopleCtrl.dispose();
    _notesCtrl.dispose();
    _qtyCtrl.dispose();
    _unitCtrl.dispose();
    super.dispose();
  }

  void _stepPeople(int delta) {
    final currentVal = int.tryParse(_peopleCtrl.text.trim()) ?? 0;
    final next = (currentVal + delta).clamp(0, 5000);
    setState(() => _peopleCtrl.text = '$next');
  }

  void _addDeliveredItem() {
    final qty = double.tryParse(_qtyCtrl.text.trim());
    if (_selectedType == null ||
        qty == null ||
        !qty.isFinite ||
        qty <= 0 ||
        qty > 100000) {
      message(context, 'Nhập số lượng hàng cứu trợ từ lớn hơn 0 đến 100000.');
      return;
    }
    final unit = _unitCtrl.text.trim().isEmpty ? 'phần' : _unitCtrl.text.trim();
    setState(() {
      final idx = _delivered.indexWhere(
        (e) =>
            e['type'].toString().trim().toLowerCase() ==
            _selectedType!.trim().toLowerCase(),
      );
      if (idx >= 0) {
        final nextQty = ((_delivered[idx]['quantity'] as num).toDouble() + qty)
            .clamp(0.0, 100000.0);
        _delivered[idx] = {
          'type': _selectedType!,
          'quantity': nextQty,
          'unit': unit,
        };
      } else if (_delivered.length >= 20) {
        message(context, 'Tối đa 20 loại hàng cứu trợ cho mỗi lần hoàn thành.');
      } else {
        _delivered.add({
          'type': _selectedType!,
          'quantity': qty,
          'unit': unit,
        });
      }
      _qtyCtrl.clear();
    });
  }

  Future<void> _pickPhoto(ImageSource source) async {
    if (_uploadingPhoto || _photos.length >= 3) return;
    if (source == ImageSource.camera) {
      final cameraOutcome = await PermissionHelper.ensureCameraPermission(
        context,
        rationale:
            'Ứng dụng cần quyền máy ảnh để chụp ảnh minh chứng hoàn thành nhiệm vụ cứu trợ.',
      );
      if (!mounted) return;
      if (cameraOutcome != PermissionOutcome.granted) {
        if (cameraOutcome == PermissionOutcome.denied) {
          message(
            context,
            'Chưa cấp quyền máy ảnh. Bạn vẫn có thể chọn ảnh có sẵn hoặc hoàn thành không cần ảnh.',
          );
        }
        return;
      }
    }
    setState(() => _uploadingPhoto = true);
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 80,
      );
      if (file == null) return;
      final Uint8List bytes = await file.readAsBytes();
      double? lat;
      double? lon;
      try {
        if (await Geolocator.isLocationServiceEnabled()) {
          final perm = await Geolocator.checkPermission();
          if (perm == LocationPermission.always ||
              perm == LocationPermission.whileInUse) {
            final pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                timeLimit: Duration(seconds: 6),
              ),
            );
            lat = pos.latitude;
            lon = pos.longitude;
          }
        }
      } catch (_) {}
      try {
        final uploaded = await reliefRepository.uploadCompletionEvidence(
          bytes,
          capturedAt: DateTime.now().toUtc(),
          latitude: lat,
          longitude: lon,
        );
        if (!mounted) return;
        setState(() {
          _photos.add((id: uploaded['id'].toString(), bytes: bytes));
        });
      } on ApiFailure catch (e) {
        if (!e.retryable) rethrow;
        if (!mounted) return;
        setState(() {
          _photos.add((id: '', bytes: bytes));
        });
        message(context, 'Đã lưu ảnh tạm trên thiết bị (sẽ tải lên khi có mạng).');
      }
    } catch (e) {
      if (mounted) message(context, e.toString());
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  void _submit({required bool minimal}) {
    if (minimal) {
      Navigator.pop(context, <String, dynamic>{});
      return;
    }
    final payload = <String, dynamic>{};
    final peopleText = _peopleCtrl.text.trim();
    if (peopleText.isNotEmpty) {
      final parsed = int.tryParse(peopleText);
      if (parsed == null || parsed < 0 || parsed > 5000) {
        message(context, 'Số người đã tiếp cận phải từ 0 đến 5000.');
        return;
      }
      payload['peopleReached'] = parsed;
    }
    if (_delivered.isNotEmpty) {
      payload['deliveredItems'] = _delivered;
    }
    final uploadedIds =
        _photos.where((p) => p.id.isNotEmpty).map((p) => p.id).toList();
    final localPhotos =
        _photos.where((p) => p.id.isEmpty).map((p) => p.bytes).toList();
    if (uploadedIds.isNotEmpty) {
      payload['evidenceIds'] = uploadedIds;
    }
    if (localPhotos.isNotEmpty) {
      payload['_localPhotos'] = localPhotos;
    }
    final notes = _notesCtrl.text.trim();
    if (notes.isNotEmpty) {
      payload['notes'] = notes;
    }
    Navigator.pop(context, payload);
  }

  @override
  Widget build(BuildContext context) {
    final catalogTypes = reliefRepository.reliefTypes;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.9;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.task_alt,
                    color: AppColors.success,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Hoàn thành nhiệm vụ',
                      style: AppTypography.sectionTitle,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.borderSubtle),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Material(
                      color: AppColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            'Ghi kết quả & ảnh sau cứu trợ (tùy chọn)',
                            style: AppTypography.bodyMedium.copyWith(
                              fontSize: 15,
                            ),
                          ),
                          subtitle: Text(
                            'Tắt nếu muốn xác nhận hoàn thành nhanh 1 chạm',
                            style: AppTypography.secondary.copyWith(
                              fontSize: 12,
                            ),
                          ),
                          value: _showDetails,
                          activeThumbColor: AppColors.primary,
                          onChanged: (v) => setState(() => _showDetails = v),
                        ),
                      ),
                    ),
                    if (_showDetails) ...[
                      const SizedBox(height: 14),
                      // Số người đã tiếp cận
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Số người đã tiếp cận thực tế',
                              style: AppTypography.bodyMedium.copyWith(
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                IconButton.filledTonal(
                                  onPressed: () => _stepPeople(-1),
                                  icon: const Icon(Icons.remove),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _peopleCtrl,
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      hintText: '0',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton.filledTonal(
                                  onPressed: () => _stepPeople(1),
                                  icon: const Icon(Icons.add),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Hàng cứu trợ đã giao
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hàng cứu trợ đã cung cấp',
                              style: AppTypography.bodyMedium.copyWith(
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                              initialValue: catalogTypes.contains(_selectedType)
                                  ? _selectedType
                                  : (catalogTypes.isNotEmpty
                                        ? catalogTypes.first
                                        : null),
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Loại hàng',
                                isDense: true,
                              ),
                              items: [
                                for (final t in catalogTypes)
                                  DropdownMenuItem(
                                    value: t,
                                    child: Text(
                                      t,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) =>
                                  setState(() => _selectedType = v),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _qtyCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Số lượng',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _unitCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Đơn vị',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.tonalIcon(
                                  onPressed: _addDeliveredItem,
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Thêm'),
                                ),
                              ],
                            ),
                            if (_delivered.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (var i = 0; i < _delivered.length; i++)
                                    InputChip(
                                      label: Text(
                                        '${_delivered[i]['type']}: ${_delivered[i]['quantity']} ${_delivered[i]['unit']}',
                                      ),
                                      onDeleted: () => setState(
                                        () => _delivered.removeAt(i),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Ảnh sau cứu trợ có xem trước ngay lập tức
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Ảnh sau cứu trợ (${_photos.length}/3)',
                                    style: AppTypography.bodyMedium.copyWith(
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                if (_uploadingPhoto)
                                  const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (_photos.isNotEmpty) ...[
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  for (var i = 0; i < _photos.length; i++)
                                    Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          child: Image.memory(
                                            _photos[i].bytes,
                                            width: 88,
                                            height: 88,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                        Positioned(
                                          top: -6,
                                          right: -6,
                                          child: InkWell(
                                            onTap: () => setState(
                                              () => _photos.removeAt(i),
                                            ),
                                            child: Container(
                                              padding: const EdgeInsets.all(4),
                                              decoration: const BoxDecoration(
                                                color: AppColors.danger,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.close,
                                                size: 14,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                            ],
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed:
                                        _uploadingPhoto || _photos.length >= 3
                                            ? null
                                            : () =>
                                                _pickPhoto(ImageSource.camera),
                                    icon: const Icon(
                                      Icons.camera_alt_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Chụp ảnh'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed:
                                        _uploadingPhoto || _photos.length >= 3
                                            ? null
                                            : () =>
                                                _pickPhoto(ImageSource.gallery),
                                    icon: const Icon(
                                      Icons.photo_library_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Thư viện'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _notesCtrl,
                        maxLength: 2000,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Ghi chú kết quả thực tế',
                          hintText:
                              'VD: Đã đưa toàn bộ người dân tới điểm tránh trú an toàn...',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: AppColors.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Quay lại'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.success,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: _uploadingPhoto
                          ? null
                          : () => _submit(minimal: !_showDetails),
                      child: Text(
                        _showDetails
                            ? 'Lưu kết quả & Hoàn thành'
                            : 'Hoàn thành ngay',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReasonForm extends StatefulWidget {
  const _ReasonForm({required this.link, this.isReturn = false});
  final bool link;
  final bool isReturn;
  @override
  State<_ReasonForm> createState() => _ReasonFormState();
}

class _ReasonFormState extends State<_ReasonForm> {
  static const _quickReturnReasons = [
    'Không thể tiếp cận do ngập sâu / sạt lở',
    'Người dân đã di chuyển đến nơi an toàn',
    'Thiếu phương tiện chuyên dụng',
  ];

  final reason = TextEditingController(), primary = TextEditingController();
  @override
  void dispose() {
    reason.dispose();
    primary.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.link
          ? 'Liên kết yêu cầu trùng'
          : widget.isReturn
          ? 'Lý do trả nhiệm vụ về chờ'
          : 'Ghi lý do',
    ),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.link) ...[
          TextField(
            controller: primary,
            decoration: const InputDecoration(labelText: 'Mã yêu cầu chính'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
        ],
        if (widget.isReturn) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset in _quickReturnReasons)
                ActionChip(
                  label: Text(preset),
                  onPressed: () => setState(() {
                    reason.text = preset;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: reason,
          maxLength: 2000,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Lý do bắt buộc'),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Quay lại'),
      ),
      FilledButton(
        onPressed:
            reason.text.trim().isEmpty ||
                (widget.link && primary.text.trim().isEmpty)
            ? null
            : () => Navigator.pop(context, {
                'reason': reason.text.trim(),
                if (widget.link) 'primaryId': primary.text.trim(),
              }),
        child: const Text('Tiếp tục'),
      ),
    ],
  );
}

void message(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<void> showDispatchGuide(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Gửi và theo dõi yêu cầu cứu trợ'),
    scrollable: true,
    content: const Text(
      '1. Chọn nhu cầu, nhập số người và mô tả tình trạng.\n\n'
      '2. Xác nhận vị trí trên bản đồ. Bạn có thể đính kèm ảnh.\n\n'
      '3. Xem lại thông tin và bấm gửi. Chờ thông báo xác nhận từ máy chủ.\n\n'
      '4. Vào Yêu cầu để xem tiến độ. Bấm biểu tượng chuông để xem thông báo.',
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Đã hiểu'),
      ),
    ],
  ),
);
