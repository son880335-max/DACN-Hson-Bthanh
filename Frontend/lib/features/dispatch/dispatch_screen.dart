import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/data/api_client.dart';
import '../../core/data/relief_repository.dart';
import '../../core/data/request_draft.dart';
import '../../core/data/request_presentation.dart';
import '../../core/widgets/evidence_preview.dart';
import '../../core/widgets/notices_dialog.dart';
import '../citizen/screens/c02_request_wizard_step1_screen.dart';
import '../citizen/screens/c08_request_detail_waiting_screen.dart';
import '../citizen/screens/c10_track_rescue_screen.dart';
import '../rescue/screens/r13_rescue_navigation_route_screen.dart';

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
  final search = TextEditingController();
  final items = <Json>[];
  late String _currentMode = widget.mode;
  String? cursor, error, status, type, urgency;
  String appliedSearch = '';
  Position? position;
  double? radius;
  bool loading = false, locating = false;
  int generation = 0;
  Timer? timer;

  bool get waiting => _currentMode == 'waiting';
  bool get admin => _currentMode == 'admin';
  bool get citizen => _currentMode == 'mine';
  bool get isRescueAssignedOrHistory =>
      _currentMode == 'assigned' || _currentMode == 'history';

  @override
  void initState() {
    super.initState();
    unawaited(load());
    timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!loading &&
          items.length <= 30 &&
          mounted &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        unawaited(load(quiet: true));
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    super.dispose();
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
      setState(() {
        if (!more) items.clear();
        items.addAll((result['items'] as List).cast<Json>());
        cursor = result['nextCursor'] as String?;
        error = null;
      });
    } catch (exception) {
      if (mounted && stamp == generation) {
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
    } finally {
      if (mounted && stamp == generation) setState(() => loading = false);
    }
  }

  Future<void> locate() async {
    setState(() => locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const ApiFailure(
          0,
          'LOCATION_OFF',
          'Hãy bật dịch vụ vị trí để lọc khoảng cách.',
        );
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        throw const ApiFailure(
          0,
          'LOCATION_DENIED',
          'Chưa có quyền vị trí. Bạn vẫn có thể lọc theo nhu cầu.',
        );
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
          onConflict: () => unawaited(load()),
        ),
      ),
    );
    if (mounted) await load();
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
      'history' => 'Lịch sử nhiệm vụ',
      _ => 'Nhiệm vụ đã nhận',
    };
    final activeTypes = reliefRepository.reliefTypes;
    final activeUrgencies = reliefRepository.urgencyLevels;
    final safeType = type != null && activeTypes.contains(type) ? type : null;
    final safeUrgency = urgency != null && activeUrgencies.contains(urgency)
        ? urgency
        : null;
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
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (isRescueAssignedOrHistory) ...[
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(
                    value: 'assigned',
                    icon: Icon(Icons.local_shipping_outlined),
                    label: Text('Đang xử lý'),
                  ),
                  ButtonSegment<String>(
                    value: 'history',
                    icon: Icon(Icons.history),
                    label: Text('Lịch sử đã xong'),
                  ),
                ],
                selected: {_currentMode},
                onSelectionChanged: (selection) {
                  final next = selection.first;
                  if (next != _currentMode) {
                    setState(() {
                      _currentMode = next;
                      cursor = null;
                      items.clear();
                    });
                    unawaited(load());
                  }
                },
              ),
              const SizedBox(height: 12),
            ],
            if (citizen) ...[
              FilledButton.icon(
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const C02RequestWizardStep1Screen(),
                    ),
                  );
                  if (mounted) await load();
                },
                icon: const Icon(Icons.add),
                label: const Text('Soạn yêu cầu cứu trợ'),
              ),
              const SizedBox(height: 12),
              const Text('Lịch sử yêu cầu đã gửi'),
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
            for (final item in items)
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
                      const SizedBox(height: 8),
                      OutlinedButton(
                        style: dispatchOutline,
                        onPressed: () => open(item),
                        child: Text(
                          waiting ? 'Xem và nhận nhiệm vụ' : 'Xem chi tiết',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (cursor != null)
              OutlinedButton(
                onPressed: loading ? null : () => load(more: true),
                child: const Text('Xem thêm'),
              ),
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
        response = await reliefRepository.queueRescueAction(id, rev, command);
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
    final result = await showDialog<Json>(
      context: context,
      builder: (_) => _CompleteTaskDialog(
        defaultPeople: ((current ?? widget.item)['people'] as num?)?.toInt(),
      ),
    );
    if (result == null || !mounted) return;
    pending = {
      'operationId': const Uuid().v4(),
      'revision': (current ?? widget.item)['revision'],
      'command': {'action': 'complete', ...result},
    };
    await submit();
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
    final typesList = ((item['types'] as List?) ?? (data['types'] as List?) ?? const []);
    final isEmergency =
        item['isEmergency'] == true || data['isEmergency'] == true;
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
    return Scaffold(
      appBar: AppBar(
        title: Text(overview ? 'Tóm tắt nhiệm vụ' : 'Chi tiết yêu cầu'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (isEmergency)
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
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
                      Icon(Icons.sos, size: 16, color: Colors.white),
                      SizedBox(width: 6),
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
              ),
            SelectableText(id),
            Text(
              statuses[status] ?? '',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text('${item['urgency'] ?? data['urgency'] ?? ''} · ${item['people'] ?? data['people'] ?? 1} người'),
            if (typesList.isNotEmpty) Text(typesList.join(', ')),
            if (legalBasis == 'vital_interest')
              const Text(
                'Căn cứ pháp lý: Bảo vệ tính mạng khẩn cấp (Luật BVDLCN 2025)',
              ),
            if (item['teamName'] != null)
              Text('Đội phụ trách: ${item['teamName']}'),
            if (item['linked'] == true)
              const Text(
                'Đây là yêu cầu liên kết. Trạng thái lấy từ yêu cầu chính.',
              ),
            if (error != null) Text(error!),
            if (busy) const LinearProgressIndicator(),
            if (data.isNotEmpty) ...[
              const Divider(),
              Text('Tình trạng: ${data['description'] ?? ''}'),
              if (typesList.isNotEmpty)
                Text('Loại nhu cầu: ${typesList.join(', ')}'),
              Text(
                'Nhóm yếu thế: Người cao tuổi: ${data['elderly'] ?? 0} • Trẻ em: ${data['children'] ?? 0} • Khuyết tật: ${data['disabled'] ?? 0} • Chăm sóc đặc biệt: ${data['special'] ?? 0}',
              ),
              if ((data['specialNotes'] ?? '').toString().trim().isNotEmpty)
                Text('Ghi chú chăm sóc: ${data['specialNotes']}'),
              Text('Địa chỉ: ${data['address'] ?? ''}'),
              Text('Chỉ dẫn: ${data['landmark'] ?? ''}'),
              Text('Liên hệ: ${contact['name'] ?? ''} · ${contact['phone'] ?? ''}'),
              if (current?['location'] case final Map location)
                Text(
                  'Tọa độ: ${location['latitude']}, ${location['longitude']}',
                ),
            ],
            if (overview)
              FilledButton(
                style: dispatchPrimary,
                onPressed: enabled ? () => send({'action': 'claim'}) : null,
                child: const Text('Nhận nhiệm vụ'),
              ),
            if (current != null && !admin && !citizen && active) ...[
              if (status == 'accepted' || status == 'travelling') ...[
                FilledButton(
                  style: dispatchPrimary,
                  onPressed: enabled
                      ? () => send({
                          'action': 'progress',
                          'progress': status == 'accepted'
                              ? 'travelling'
                              : 'arrived',
                        })
                      : null,
                  child: Text(
                    status == 'accepted' ? 'Đang di chuyển' : 'Xác nhận đã đến nơi',
                  ),
                ),
                const SizedBox(height: 8),
              ] else if (status == 'arrived') ...[
                FilledButton.icon(
                  style: dispatchPrimary,
                  onPressed: enabled ? _completeTask : null,
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('Hoàn thành nhiệm vụ'),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton(
                onPressed: () {
                  final loc = current?['location'] as Json?;
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => R13RescueNavigationRouteScreen(
                        taskId: id,
                        address: (data['address'] ?? '').toString(),
                        targetLat: (loc?['latitude'] as num?)?.toDouble(),
                        targetLon: (loc?['longitude'] as num?)?.toDouble(),
                      ),
                    ),
                  );
                },
                child: const Text('Xem bản đồ & Dẫn đường'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: enabled ? () => withReason('return') : null,
                child: const Text('Trả nhiệm vụ về chờ'),
              ),
              const SizedBox(height: 8),
            ],
            if (admin &&
                current != null &&
                active &&
                item['linked'] != true &&
                item['verification'] == 'valid') ...[
              FilledButton(
                onPressed: enabled ? assign : null,
                child: Text(status == 'waiting' ? 'Phân công' : 'Chuyển đội'),
              ),
              const SizedBox(height: 8),
              if (status == 'waiting') ...[
                OutlinedButton(
                  onPressed: enabled ? () => withReason('link') : null,
                  child: const Text('Liên kết với yêu cầu chính'),
                ),
                const SizedBox(height: 8),
              ],
            ],
            if (current?['outcome'] != null ||
                (current?['completionEvidence'] as List?)?.isNotEmpty == true ||
                current?['feedback'] != null) ...[
              const Divider(height: 24),
              Text(
                'Kết quả cứu trợ & Bằng chứng',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (current?['outcome'] case final Json outcome) ...[
                if (outcome['completedAt'] != null)
                  Text(
                    'Thời gian hoàn thành: ${formatTimestamp(outcome['completedAt']?.toString(), seconds: true)}',
                  ),
                if (outcome['peopleReached'] != null)
                  Text('Số người đã tiếp cận: ${outcome['peopleReached']} người'),
                if ((outcome['deliveredItems'] as List? ?? []).isNotEmpty)
                  Text(
                    'Hàng đã giao: ${(outcome['deliveredItems'] as List).map((d) => '${d['type']} (${d['quantity']} ${d['unit'] ?? 'phần'})').join(', ')}',
                  ),
                if ((outcome['notes'] ?? '').toString().isNotEmpty)
                  Text('Ghi chú: ${outcome['notes']}'),
              ],
              if (current?['completionEvidence'] case final List compEv
                  when compEv.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final ev in compEv)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RemoteEvidencePreview(id: ev['id'].toString()),
                          if (ev['capturedAt'] != null)
                            Text(
                              formatTimestamp(ev['capturedAt']?.toString()),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                  ],
                ),
              ],
              if (current?['feedback'] case final Json fb) ...[
                const SizedBox(height: 8),
                Text(
                  'Phản hồi của người dân: ${fb['confirmedReceived'] == true ? 'Đã nhận hỗ trợ' : 'Chưa xác nhận'}${fb['rating'] != null ? ' • ${fb['rating']}/5 sao' : ''}',
                ),
                if ((fb['comment'] ?? '').toString().isNotEmpty)
                  Text('Nhận xét: ${fb['comment']}'),
              ],
              const Divider(height: 24),
            ],
            if ((citizen || admin) && current != null) ...[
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
              if (citizen)
                OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => C10TrackRescueScreen(requestId: id),
                    ),
                  ),
                  child: const Text('Theo dõi trên bản đồ'),
                ),
            ],
            if (pending != null && !busy)
              FilledButton(
                onPressed: submit,
                child: const Text('Thử lại cùng thao tác'),
              ),
            if (error != null && !overview)
              OutlinedButton(
                onPressed: read,
                child: const Text('Tải lại chi tiết'),
              ),
            for (final event in (current?['events'] as List? ?? []))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  eventLabels[event['action']] ?? 'Cập nhật nhiệm vụ',
                ),
                subtitle: Text(
                  '${event['at']}${event['details']?['reason'] == null ? '' : '\nLý do: ${event['details']['reason']}'}',
                ),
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

class _CompleteTaskDialog extends StatefulWidget {
  const _CompleteTaskDialog({this.defaultPeople});
  final int? defaultPeople;

  @override
  State<_CompleteTaskDialog> createState() => _CompleteTaskDialogState();
}

class _CompleteTaskDialogState extends State<_CompleteTaskDialog> {
  final _peopleCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController();
  final _unitCtrl = TextEditingController(text: 'phần');
  final List<Json> _delivered = [];
  final List<String> _evidenceIds = [];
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

  void _addDeliveredItem() {
    final qty = double.tryParse(_qtyCtrl.text.trim());
    if (_selectedType == null || qty == null || !qty.isFinite || qty <= 0 || qty > 100000) {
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
    if (_uploadingPhoto || _evidenceIds.length >= 3) return;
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
      } catch (_) {}
      final uploaded = await reliefRepository.uploadCompletionEvidence(
        bytes,
        capturedAt: DateTime.now().toUtc(),
        latitude: lat,
        longitude: lon,
      );
      if (!mounted) return;
      setState(() {
        _evidenceIds.add(uploaded['id'].toString());
      });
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
    if (_evidenceIds.isNotEmpty) {
      payload['evidenceIds'] = _evidenceIds;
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
    return AlertDialog(
      title: const Text('Hoàn thành nhiệm vụ'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Bạn có thể bấm "Hoàn thành ngay" để xác nhận nhanh, hoặc ghi thêm kết quả thực tế nếu cần.',
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ghi kết quả & ảnh sau cứu trợ (tùy chọn)'),
            value: _showDetails,
            onChanged: (v) => setState(() => _showDetails = v),
          ),
          if (_showDetails) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _peopleCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Số người đã tiếp cận thực tế',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Hàng cứu trợ đã cung cấp',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    initialValue: catalogTypes.contains(_selectedType)
                        ? _selectedType
                        : (catalogTypes.isNotEmpty ? catalogTypes.first : null),
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Loại hàng'),
                    items: [
                      for (final t in catalogTypes)
                        DropdownMenuItem(
                          value: t,
                          child: Text(t, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => setState(() => _selectedType = v),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Số lượng'),
                  ),
                ),
                IconButton(
                  tooltip: 'Thêm hàng đã giao',
                  onPressed: _addDeliveredItem,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            if (_delivered.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < _delivered.length; i++)
                    InputChip(
                      label: Text(
                        '${_delivered[i]['type']}: ${_delivered[i]['quantity']} ${_delivered[i]['unit']}',
                      ),
                      onDeleted: () => setState(() => _delivered.removeAt(i)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Ảnh sau cứu trợ (${_evidenceIds.length}/3)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _uploadingPhoto || _evidenceIds.length >= 3
                      ? null
                      : () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Chụp ảnh'),
                ),
                OutlinedButton.icon(
                  onPressed: _uploadingPhoto || _evidenceIds.length >= 3
                      ? null
                      : () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Thư viện'),
                ),
              ],
            ),
            if (_uploadingPhoto) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            TextField(
              controller: _notesCtrl,
              maxLength: 2000,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Ghi chú kết quả thực tế',
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          onPressed: _uploadingPhoto
              ? null
              : () => _submit(minimal: !_showDetails),
          child: Text(_showDetails ? 'Lưu kết quả & Hoàn thành' : 'Hoàn thành ngay'),
        ),
      ],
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
