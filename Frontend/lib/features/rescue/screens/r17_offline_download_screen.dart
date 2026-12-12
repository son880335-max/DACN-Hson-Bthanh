import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/offline_pack_store.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/data/vietnam_regions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/pagination_bar.dart';
import '../../../core/widgets/sync_status.dart';
import '../../../core/widgets/vietnam_map_widget.dart';
import '../widgets/hazard_report_sheet.dart';
import 'rescue_hazards_screen.dart';

/// Tab Nhiệm vụ cứu trợ (gộp tìm/nhận đơn trực tuyến và tải bản đồ + đơn ngoại tuyến theo khu vực).
class R17OfflineDownloadScreen extends StatefulWidget {
  final bool embedded;
  const R17OfflineDownloadScreen({super.key, this.embedded = false});

  @override
  State<R17OfflineDownloadScreen> createState() =>
      _R17OfflineDownloadScreenState();
}

class _R17OfflineDownloadScreenState extends State<R17OfflineDownloadScreen> {
  final _scrollCtrl = ScrollController();
  final _searchCtrl = TextEditingController();

  String _registeredProvince = vietnamProvinces.first;
  String _selectedProvince = vietnamProvinces.first;
  String _urgencyFilter = 'all'; // 'all' | 'sos' | 'high'
  bool _online = true;
  bool _loadingRequests = false;
  String? _downloadingProvince;
  double _downloadProgress = 0.0;
  String? _claimingId;

  List<DownloadedMapPack> _downloadedPacks = [];
  List<Map<String, dynamic>> _onlineRequests = [];
  String? _requestsNextCursor;
  int _currentPage = 1;
  bool _loadingMoreRequests = false;
  int _remoteHazardCount = 0;

  @override
  void initState() {
    super.initState();
    reliefRepository.addListener(_onRepoChanged);
    _initLoad();
  }

  @override
  void dispose() {
    reliefRepository.removeListener(_onRepoChanged);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  void _onRepoChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _initLoad() async {
    await reliefRepository.purgeExpiredRescueBundles(notify: false);
    await _loadLocalPacks();

    // Ưu tiên khu vực đội đã đăng ký
    String? teamProvince = reliefRepository.cachedMyTeam?['province']?.toString();
    if (teamProvince == null || !vietnamProvinces.contains(teamProvince)) {
      try {
        final team = await reliefRepository.getMyTeam();
        teamProvince = team['province']?.toString();
      } catch (_) {}
    }
    if (mounted &&
        teamProvince != null &&
        vietnamProvinces.contains(teamProvince)) {
      setState(() {
        _registeredProvince = teamProvince!;
        _selectedProvince = teamProvince;
      });
    }
    await _loadAreaData();
  }

  Future<void> _loadLocalPacks() async {
    try {
      final list = await offlinePackStore.listDownloaded();
      if (mounted) setState(() => _downloadedPacks = list);
    } catch (_) {}
  }

  Future<void> _loadAreaData() async {
    setState(() => _loadingRequests = true);
    try {
      final params = <String, String>{
        'mode': 'waiting',
        'province': _selectedProvince,
      };
      final res = await reliefRepository.api.json(
        'GET',
        '/dispatch?${Uri(queryParameters: params).query}',
      );
      final items = (res['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      var hazardCount = reliefRepository.hazardsForProvince(_selectedProvince).length;
      try {
        final overview = await reliefRepository.mapOverview(
          province: _selectedProvince,
        );
        final remoteHaz = (overview['hazards'] as List? ?? []).length;
        final localHaz = reliefRepository
            .hazardsForProvince(_selectedProvince)
            .where((h) => h['localOnly'] == true)
            .length;
        hazardCount = remoteHaz + localHaz;
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _online = true;
        _currentPage = 1;
        _onlineRequests = items;
        _requestsNextCursor = res['nextCursor']?.toString();
        _remoteHazardCount = hazardCount;
      });
    } on ApiFailure catch (e) {
      if (!mounted) return;
      if (e.retryable) {
        setState(() {
          _online = false;
          _currentPage = 1;
          _requestsNextCursor = null;
          _remoteHazardCount =
              reliefRepository.hazardsForProvince(_selectedProvince).length;
        });
      } else {
        showFailure(context, e.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _online = false;
          _currentPage = 1;
          _requestsNextCursor = null;
          _remoteHazardCount =
              reliefRepository.hazardsForProvince(_selectedProvince).length;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingRequests = false);
    }
  }

  Future<void> _loadMoreRequestsPage(int safePage, int totalLoaded) async {
    if (safePage * kAppPageSize < totalLoaded) {
      setState(() => _currentPage = safePage + 1);
      _scrollToTop();
      return;
    }
    final cursor = _requestsNextCursor;
    if (!_online || _loadingMoreRequests || cursor == null || cursor.isEmpty) {
      return;
    }
    setState(() => _loadingMoreRequests = true);
    try {
      final params = <String, String>{
        'mode': 'waiting',
        'province': _selectedProvince,
        'before': cursor,
      };
      final res = await reliefRepository.api.json(
        'GET',
        '/dispatch?${Uri(queryParameters: params).query}',
      );
      if (!mounted) return;
      final fetched = (res['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      setState(() {
        _onlineRequests = [
          ..._onlineRequests,
          ...fetched.where(
            (r) => !_onlineRequests.any((x) => x['id'] == r['id']),
          ),
        ];
        _requestsNextCursor = res['nextCursor']?.toString();
        _currentPage = safePage + 1;
      });
      _scrollToTop();
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } finally {
      if (mounted) setState(() => _loadingMoreRequests = false);
    }
  }

  Future<void> _downloadArea(String province) async {
    final bounds = vietnamProvinceBounds[province];
    if (bounds == null) {
      showFailure(context, 'Vui lòng chọn tỉnh/thành phố hợp lệ.');
      return;
    }
    setState(() {
      _downloadingProvince = province;
      _downloadProgress = 0.05;
    });
    try {
      // 1. Tải bản đồ ngoại tuyến vùng tỉnh
      await offlinePackStore.downloadRegion(
        province: province,
        bounds: bounds,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = (p * 0.8).clamp(0.05, 0.8));
        },
      );
      if (mounted) setState(() => _downloadProgress = 0.85);

      // 2. Tải gói đơn cứu trợ khả dụng + cảnh báo nguy hiểm thuộc phạm vi tỉnh
      final bundle = await reliefRepository.downloadRescueOfflineBundle(
        province: province,
      );
      await _loadLocalPacks();
      if (!mounted) return;
      final availableCount = (bundle['availableTasks'] as List? ?? []).length;
      setState(() {
        _online = true;
        _selectedProvince = province;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã tải bản đồ và $availableCount đơn cứu trợ tại $province.',
          ),
          backgroundColor: AppColors.primary,
        ),
      );
      await _loadAreaData();
    } on ApiFailure catch (e) {
      if (mounted) {
        if (e.retryable) setState(() => _online = false);
        showFailure(context, e.message);
      }
    } catch (_) {
      if (mounted) {
        showFailure(
          context,
          'Chưa tải được dữ liệu ngoại tuyến cho $province.',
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

  Future<void> _deleteArea(String province, String? packFilename) async {
    if (!_online) return;
    if (packFilename != null) {
      await offlinePackStore.deletePack(packFilename);
    } else {
      for (final p in _downloadedPacks.where((e) => e.province == province)) {
        await offlinePackStore.deletePack(p.filename);
      }
    }
    await reliefRepository.clearRescueProvinceBundle(province);
    await _loadLocalPacks();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã xóa bản đồ và dữ liệu đơn ngoại tuyến của $province.'),
        backgroundColor: AppColors.primary,
      ),
    );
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

  Future<void> _claimRequest(Map<String, dynamic> item) async {
    final id = item['id']?.toString() ?? '';
    if (id.isEmpty || _claimingId != null) return;
    setState(() => _claimingId = id);
    try {
      final rev = (item['revision'] as num?)?.toInt() ?? 1;
      final res = await reliefRepository.queueRescueAction(
        id,
        rev,
        {'action': 'claim'},
        taskSnapshot: item,
      );
      if (!mounted) return;
      final queued = res['queued'] == true;
      setState(() {
        _onlineRequests.removeWhere((e) => e['id']?.toString() == id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            queued
                ? 'Đã tiếp nhận nhiệm vụ (chờ đồng bộ).'
                : 'Đã tiếp nhận nhiệm vụ.',
          ),
          backgroundColor: AppColors.primary,
        ),
      );
      if (!queued) {
        unawaited(
          reliefRepository
              .downloadRescueOfflineBundle(province: _selectedProvince)
              .catchError((_) => <String, dynamic>{}),
        );
      }
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } finally {
      if (mounted) setState(() => _claimingId = null);
    }
  }

  DownloadedMapPack? _packForProvince(String province) {
    for (final p in _downloadedPacks) {
      if (p.province == province) return p;
    }
    return null;
  }

  bool _isProvinceDownloaded(String province) {
    return _packForProvince(province) != null ||
        reliefRepository.rescueProvinceBundles.containsKey(province);
  }

  List<String> _downloadedProvinces() {
    final set = <String>{
      for (final p in _downloadedPacks)
        if (p.province.isNotEmpty) p.province,
      ...reliefRepository.rescueProvinceBundles.keys,
    };
    final list = set.toList()..sort();
    return list;
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes > 0) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    return 'Đã lưu';
  }

  List<Map<String, dynamic>> _filteredRequests() {
    final base = _online
        ? _onlineRequests
        : reliefRepository.availableOfflineTasksForProvince(_selectedProvince);
    final q = _searchCtrl.text.trim().toLowerCase();
    return base.where((item) {
      final isSos =
          item['isEmergency'] == true || item['data']?['isEmergency'] == true;
      final urgency = (item['urgency'] ?? '').toString();
      if (_urgencyFilter == 'sos' && !isSos) return false;
      if (_urgencyFilter == 'high' &&
          !isSos &&
          urgency != 'Khẩn cấp' &&
          urgency != 'Cao') {
        return false;
      }
      if (q.isEmpty) return true;
      final addr =
          (item['data']?['address'] ?? item['region'] ?? '').toString().toLowerCase();
      final name = (item['contact']?['name'] ?? '').toString().toLowerCase();
      final types = (item['types'] as List? ?? []).join(' ').toLowerCase();
      return addr.contains(q) || name.contains(q) || types.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final regPack = _packForProvince(_registeredProvince);
    final regDownloaded = _isProvinceDownloaded(_registeredProvince);
    final selectedDownloaded = _isProvinceDownloaded(_selectedProvince);
    final downloadedProvs = _downloadedProvinces();
    final requests = _filteredRequests();
    final conflicts = reliefRepository.rescueConflicts;
    final hazardCount = _online
        ? _remoteHazardCount
        : reliefRepository.hazardsForProvince(_selectedProvince).length;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Nhiệm vụ cứu trợ',
        showBackButton: !widget.embedded,
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _online
                  ? AppColors.successContainer
                  : AppColors.dangerContainer,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              _online ? 'Trực tuyến' : 'Ngoại tuyến',
              style: AppTypography.secondary.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _online ? AppColors.success : AppColors.danger,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Tải lại',
            onPressed: _loadingRequests ? null : _loadAreaData,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_hazard_missions',
        backgroundColor: AppColors.danger,
        foregroundColor: Colors.white,
        onPressed: () async {
          final reported = await showHazardReportSheet(
            context,
            initialProvince: _selectedProvince,
          );
          if (reported && mounted) await _loadAreaData();
        },
        icon: const Icon(Icons.warning_amber_rounded),
        label: const Text('Báo nguy hiểm'),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadAreaData,
          child: ListView(
            controller: _scrollCtrl,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
            children: [
              // 1. Tải bản đồ ngoại tuyến khu vực hoạt động
              Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.borderSubtle),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    Text(
                      'Bản đồ ngoại tuyến khu vực hoạt động',
                      style: AppTypography.sectionTitle,
                    ),
                    const SizedBox(height: 10),

                    // Khu vực đội đăng ký (ưu tiên đề xuất)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'KHU VỰC ĐỘI ĐĂNG KÝ (ĐỀ XUẤT)',
                            style: AppTypography.secondary.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryDark,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _registeredProvince,
                            style: AppTypography.cardTitle,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            regDownloaded
                                ? 'Đã tải ${regPack != null ? _formatSize(regPack.sizeBytes) : ''} • ${reliefRepository.availableOfflineTasksForProvince(_registeredProvince).length} đơn khả dụng'
                                : 'Chưa tải dữ liệu ngoại tuyến',
                            style: AppTypography.secondary.copyWith(
                              color: AppColors.primaryDark,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 10),
                          if (regDownloaded)
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed:
                                        !_online || _downloadingProvince != null
                                        ? null
                                        : () => _downloadArea(_registeredProvince),
                                    child: const Text('Cập nhật'),
                                  ),
                                ),
                                if (_online) ...[
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.danger,
                                    ),
                                    onPressed: () => _deleteArea(
                                      _registeredProvince,
                                      regPack?.filename,
                                    ),
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
                                    label: const Text('Xóa'),
                                  ),
                                ],
                              ],
                            )
                          else
                            FilledButton(
                              onPressed:
                                  !_online || _downloadingProvince != null
                                  ? null
                                  : () => _downloadArea(_registeredProvince),
                              child: const Text('Tải khu vực'),
                            ),
                          if (_downloadingProvince == _registeredProvince) ...[
                            const SizedBox(height: 8),
                            LinearProgressIndicator(value: _downloadProgress),
                            const SizedBox(height: 4),
                            Text(
                              'Đang tải $_registeredProvince... ${(_downloadProgress * 100).round()}%',
                              style: AppTypography.secondary.copyWith(fontSize: 12),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Chọn khu vực khác
                    Text('Chọn khu vực khác', style: AppTypography.secondaryMedium),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: _selectedProvince,
                            isExpanded: true,
                            items: vietnamProvinces
                                .map(
                                  (p) => DropdownMenuItem(
                                    value: p,
                                    child: Text(
                                      p == _registeredProvince
                                          ? '$p (Đã đăng ký)'
                                          : p,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: _downloadingProvince != null
                                ? null
                                : (v) {
                                    if (v != null && v != _selectedProvince) {
                                      setState(() {
                                        _selectedProvince = v;
                                        _currentPage = 1;
                                      });
                                      _loadAreaData();
                                    }
                                  },
                          ),
                        ),
                        if (_selectedProvince != _registeredProvince) ...[
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: !_online || _downloadingProvince != null
                                ? null
                                : () => _downloadArea(_selectedProvince),
                            child: Text(
                              selectedDownloaded ? 'Cập nhật' : 'Tải về',
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (_downloadingProvince != null &&
                        _downloadingProvince != _registeredProvince) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: _downloadProgress),
                      const SizedBox(height: 4),
                      Text(
                        'Đang tải $_downloadingProvince... ${(_downloadProgress * 100).round()}%',
                        style: AppTypography.secondary.copyWith(fontSize: 12),
                      ),
                    ],

                    // Danh sách khu vực đã tải
                    if (downloadedProvs.isNotEmpty) ...[
                      const Divider(height: 20),
                      Text(
                        'Khu vực đã tải (${downloadedProvs.length})',
                        style: AppTypography.secondaryMedium,
                      ),
                      const SizedBox(height: 4),
                      for (final prov in downloadedProvs) ...[
                        Builder(
                          builder: (_) {
                            final pack = _packForProvince(prov);
                            final availCount = reliefRepository
                                .availableOfflineTasksForProvince(prov)
                                .length;
                            final isSelected = prov == _selectedProvince;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              onTap: () {
                                setState(() {
                                  _selectedProvince = prov;
                                  _currentPage = 1;
                                });
                                _loadAreaData();
                              },
                              title: Text(
                                isSelected ? '$prov • Đang xem' : prov,
                                style: AppTypography.bodyMedium.copyWith(
                                  color: isSelected
                                      ? AppColors.primary
                                      : AppColors.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                '${pack != null ? _formatSize(pack.sizeBytes) : 'Đã lưu'} • $availCount đơn khả dụng',
                                style: AppTypography.secondary.copyWith(fontSize: 12),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (pack != null)
                                    IconButton(
                                      tooltip: 'Xem bản đồ đã tải',
                                      icon: const Icon(Icons.visibility_outlined),
                                      onPressed: () => _previewDownloadedPack(pack),
                                    ),
                                  if (_online)
                                    IconButton(
                                      tooltip: 'Xóa gói khu vực',
                                      color: AppColors.danger,
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () =>
                                          _deleteArea(prov, pack?.filename),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ],
                ),
                ),
              ),
              const SizedBox(height: 12),

              // 2. Thanh xem điểm nguy hiểm của khu vực (không cần nhận đơn trước)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          RescueHazardsScreen(province: _selectedProvince),
                    ),
                  );
                  if (mounted) _loadAreaData();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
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
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '$hazardCount điểm nguy hiểm tại $_selectedProvince',
                          style: AppTypography.bodyMedium.copyWith(
                            color: AppColors.warning,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: AppColors.warning),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Xung đột đồng bộ (nếu có)
              if (conflicts.isNotEmpty) ...[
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
                          'Xung đột đồng bộ',
                          style: AppTypography.cardTitle.copyWith(
                            color: AppColors.danger,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (c['conflictReason'] ?? c['message'] ?? '').toString(),
                          style: AppTypography.body,
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => reliefRepository
                                .dismissRescueConflict(c['id'].toString()),
                            child: const Text('Đã xem'),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],

              // 3. Danh sách đơn cần trợ giúp trong khu vực đang chọn
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Đơn cần trợ giúp • $_selectedProvince',
                      style: AppTypography.sectionTitle,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text('${requests.length} đơn', style: AppTypography.secondary),
                ],
              ),
              const SizedBox(height: 8),

              if (_loadingRequests)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: LinearProgressIndicator(),
                ),

              if (!_online && !selectedDownloaded)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.warningContainer,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.warningBorder),
                  ),
                  child: Text(
                    downloadedProvs.isEmpty
                        ? 'Chưa tải dữ liệu ngoại tuyến cho khu vực nào.'
                        : 'Chưa tải dữ liệu ngoại tuyến cho $_selectedProvince. Chọn khu vực đã tải ở phía trên để xem đơn khả dụng.',
                    style: AppTypography.body.copyWith(color: AppColors.warning),
                  ),
                )
              else ...[
                TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Tìm theo địa chỉ, nhu cầu...',
                    prefixIcon: Icon(Icons.search, size: 20),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() => _currentPage = 1),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Tất cả'),
                      selected: _urgencyFilter == 'all',
                      onSelected: (_) => setState(() {
                        _urgencyFilter = 'all';
                        _currentPage = 1;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('SOS'),
                      selected: _urgencyFilter == 'sos',
                      onSelected: (_) => setState(() {
                        _urgencyFilter = 'sos';
                        _currentPage = 1;
                      }),
                    ),
                    ChoiceChip(
                      label: const Text('Khẩn cấp / Cao'),
                      selected: _urgencyFilter == 'high',
                      onSelected: (_) => setState(() {
                        _urgencyFilter = 'high';
                        _currentPage = 1;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (requests.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Text(
                      'Không có đơn cần trợ giúp nào tại $_selectedProvince.',
                      style: AppTypography.secondary,
                    ),
                  ),
                ...() {
                  final safePage = clampPage(_currentPage, requests.length);
                  final pageRequests = paginateSlice(requests, safePage);
                  final hasNext = hasNextPagedItem(
                    safePage,
                    requests.length,
                    hasRemoteMore: _online && _requestsNextCursor != null,
                  );
                  return [
                    for (final item in pageRequests)
                      _buildAvailableRequestCard(item),
                    PaginationBar(
                      currentPage: safePage,
                      currentCount: pageRequests.length,
                      hasPrevious: safePage > 1,
                      hasNext: hasNext,
                      loading: _loadingMoreRequests,
                      onPrevious: () {
                        setState(() => _currentPage = safePage - 1);
                        _scrollToTop();
                      },
                      onNext: () =>
                          _loadMoreRequestsPage(safePage, requests.length),
                    ),
                  ];
                }(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAvailableRequestCard(Map<String, dynamic> item) {
    final isSos =
        item['isEmergency'] == true || item['data']?['isEmergency'] == true;
    final id = item['id']?.toString() ?? '';
    final types = (item['types'] as List? ?? []).join(', ');
    final address =
        (item['data']?['address'] ?? item['region'] ?? '').toString();
    final contactName = (item['contact']?['name'] ?? '').toString();
    final people = (item['people'] ?? item['data']?['people'] ?? 1).toString();
    final urgency = (item['urgency'] ?? '').toString();
    final claiming = _claimingId == id;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSos ? const Color(0xFFDC2626) : AppColors.borderSubtle,
          width: isSos ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (isSos) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDC2626),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'SOS',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (urgency.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warningContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    urgency,
                    style: AppTypography.secondary.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.warning,
                    ),
                  ),
                ),
              const Spacer(),
              Text('$people người', style: AppTypography.secondary),
            ],
          ),
          const SizedBox(height: 6),
          if (contactName.isNotEmpty)
            Text(contactName, style: AppTypography.cardTitle),
          if (address.isNotEmpty)
            Text(address, style: AppTypography.body),
          if (types.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(types, style: AppTypography.secondary),
            ),
          const SizedBox(height: 10),
          // Đơn chưa nhận: chỉ có nút Nhận nhiệm vụ (không có nút Chỉ đường)
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: claiming ? null : () => _claimRequest(item),
              icon: claiming
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.handshake_outlined, size: 18),
              label: const Text('Nhận nhiệm vụ'),
            ),
          ),
        ],
      ),
    );
  }
}
