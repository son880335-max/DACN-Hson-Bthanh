import 'package:flutter/material.dart';

import '../../../core/data/api_client.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/pagination_bar.dart';
import '../../../core/widgets/sync_status.dart';
import 'm08_admin_team_detail_approval_screen.dart';

class M07AdminPendingTeamsScreen extends StatefulWidget {
  const M07AdminPendingTeamsScreen({super.key});

  @override
  State<M07AdminPendingTeamsScreen> createState() =>
      _M07AdminPendingTeamsScreenState();
}

class _M07AdminPendingTeamsScreenState
    extends State<M07AdminPendingTeamsScreen> {
  String? _statusFilter = 'pending';
  List<Map<String, dynamic>> _teams = [];
  String? _nextCursor;
  int? _total;
  int _currentPage = 1;
  bool _loading = true;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final page = await reliefRepository.adminListTeamsPage(
        status: _statusFilter,
      );
      if (!mounted) return;
      setState(() {
        _teams = List<Map<String, dynamic>>.from(page['items'] as List);
        _nextCursor = page['nextCursor']?.toString();
        _total = page['total'] as int?;
        _currentPage = 1;
      });
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _goNextPage(int safePage) async {
    if (safePage * kAppPageSize < _teams.length) {
      setState(() => _currentPage = safePage + 1);
      return;
    }
    if (_loadingMore || _nextCursor == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await reliefRepository.adminListTeamsPage(
        status: _statusFilter,
        before: _nextCursor,
      );
      if (!mounted) return;
      final fetched = List<Map<String, dynamic>>.from(page['items'] as List);
      setState(() {
        _teams = [
          ..._teams,
          ...fetched.where(
            (e) => !_teams.any((x) => x['accountId'] == e['accountId']),
          ),
        ];
        _nextCursor = page['nextCursor']?.toString();
        _total = (page['total'] as int?) ?? _total;
        _currentPage = safePage + 1;
      });
    } on ApiFailure catch (e) {
      if (mounted) showFailure(context, e.message);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openTeamDetail(String teamId) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => M08AdminTeamDetailApprovalScreen(teamId: teamId),
      ),
    );
    if (changed == true) await _load();
  }

  String _statusLabel(String s) => switch (s) {
    'approved' => 'Đã duyệt',
    'rejected' => 'Từ chối',
    'suspended' => 'Tạm đình chỉ',
    _ => 'Chờ duyệt',
  };

  Color _statusBg(String s) => switch (s) {
    'approved' => AppColors.successContainer,
    'rejected' || 'suspended' => AppColors.dangerContainer,
    _ => AppColors.warningContainer,
  };

  Color _statusFg(String s) => switch (s) {
    'approved' => AppColors.success,
    'rejected' || 'suspended' => AppColors.danger,
    _ => AppColors.warning,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Quản lý đội cứu hộ',
        showBackButton: false,
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  for (final item in <String?, String>{
                    'pending': 'Chờ duyệt',
                    'approved': 'Đã duyệt',
                    'rejected': 'Từ chối',
                    'suspended': 'Đình chỉ',
                    null: 'Tất cả',
                  }.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(item.value),
                        selected: _statusFilter == item.key,
                        onSelected: (_) {
                          setState(() => _statusFilter = item.key);
                          _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: _teams.isEmpty && !_loading
                  ? Center(
                      child: Text(
                        'Không có hồ sơ đội nào trong mục này.',
                        style: AppTypography.body,
                      ),
                    )
                  : () {
                      final safePage = clampPage(_currentPage, _teams.length);
                      final pageTeams = paginateSlice(_teams, safePage);
                      final hasNext = hasNextPagedItem(
                        safePage,
                        _teams.length,
                        hasRemoteMore: _nextCursor != null,
                      );
                      return ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: pageTeams.length +
                            ((safePage > 1 || hasNext) ? 1 : 0),
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          if (index >= pageTeams.length) {
                            return PaginationBar(
                              currentPage: safePage,
                              currentCount: pageTeams.length,
                              totalCount: _total,
                              hasPrevious: safePage > 1,
                              hasNext: hasNext,
                              loading: _loadingMore,
                              onPrevious: () =>
                                  setState(() => _currentPage = safePage - 1),
                              onNext: () => _goNextPage(safePage),
                            );
                          }
                          final team = pageTeams[index];
                        final status = (team['status'] ?? 'pending').toString();
                        final communes = (team['communes'] as List? ?? [])
                            .join(', ');
                        return InkWell(
                          onTap: () => _openTeamDetail(team['accountId']),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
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
                                    Expanded(
                                      child: Text(
                                        team['teamName'] ?? '',
                                        style: AppTypography.cardTitle,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _statusBg(status),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _statusLabel(status),
                                        style: AppTypography.chip.copyWith(
                                          color: _statusFg(status),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Phụ trách: ${team['leaderName']} • ${team['contactPhone']}',
                                  style: AppTypography.secondary,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Địa bàn: ${team['province']}${communes.isNotEmpty ? ' ($communes)' : ''}',
                                  style: AppTypography.body,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${team['memberCount'] ?? 1} thành viên • ${team['documentCount'] ?? 0} tệp minh chứng',
                                  style: AppTypography.secondary,
                                ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    }(),
            ),
          ],
        ),
      ),
    );
  }
}
