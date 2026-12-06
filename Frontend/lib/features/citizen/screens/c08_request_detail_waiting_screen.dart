import '../../../core/data/request_presentation.dart';

import 'package:flutter/material.dart';

import '../../../core/widgets/evidence_preview.dart';
import '../../../core/widgets/request_review_panel.dart';
import 'c02_request_wizard_step1_screen.dart';
import '../../../core/data/relief_repository.dart';
import '../../../core/data/request_draft.dart';
import '../../../core/widgets/sync_status.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/status_chip.dart';
import 'c10_track_rescue_screen.dart';

class C08RequestDetailWaitingScreen extends StatefulWidget {
  final String requestId;
  final ReliefStatus initialStatus;
  final String? title;
  final String? address;
  final int? people;
  final String? urgency;

  const C08RequestDetailWaitingScreen({
    super.key,
    this.requestId = 'CR-0247',
    this.initialStatus = ReliefStatus.pending,
    this.title,
    this.address,
    this.people,
    this.urgency,
  });

  @override
  State<C08RequestDetailWaitingScreen> createState() =>
      _C08RequestDetailWaitingScreenState();
}

class _C08RequestDetailWaitingScreenState
    extends State<C08RequestDetailWaitingScreen> {
  ReliefStatus _currentStatus = ReliefStatus.pending;
  Json? _request;
  String? _error;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final value = await reliefRepository.detail(widget.requestId);
      if (!mounted) return;
      setState(() {
        _request = value;
        _error = null;
        _currentStatus = stageStatus(value['stage']);
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _showCancelDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Xác nhận hủy yêu cầu', style: AppTypography.cardTitle),
        content: const Text(
          'Hủy yêu cầu cứu trợ này? Bạn chỉ có thể hủy khi chưa có đội tiếp nhận. Hãy chờ xác nhận kết quả trước khi gửi yêu cầu mới.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Quay lại'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận hủy'),
          ),
        ],
      ),
    );
    if (confirmed != true || _request == null) return;
    try {
      final result = await reliefRepository.cancel(_request!);
      if (!mounted) return;
      showFailure(
        context,
        result['pending'] == true
            ? 'Đang chờ xác nhận hủy. Bạn chưa thể gửi yêu cầu mới.'
            : 'Đã hủy yêu cầu.',
      );
      await _reload();
    } catch (error) {
      if (mounted) showFailure(context, error);
      await _reload();
    }
  }

  Future<void> _showFeedbackDialog() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _FeedbackDialog(
        requestId: widget.requestId,
        existing: _request?['feedback'] as Json?,
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã ghi nhận xác nhận và phản hồi của bạn.'),
          backgroundColor: AppColors.primary,
        ),
      );
      await _reload();
    }
  }

  Future<void> _edit() async {
    if (_request == null) return;
    try {
      final latest = await reliefRepository.detail(widget.requestId);
      if (!mounted) return;
      if (latest['cached'] == true || latest['stage'] != 'waiting') {
        throw 'Hãy tải lại yêu cầu. Bạn chỉ có thể sửa khi chưa có đội tiếp nhận.';
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => C02RequestWizardStep1Screen(
            draft: RequestDraft.fromRequest(latest),
          ),
        ),
      );
      await _reload();
    } catch (error) {
      if (mounted) showFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    if (request == null) {
      return Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: AppHeader(
          title: 'Chi tiết yêu cầu',
          actions: [
            IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
          ],
        ),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!),
                ),
        ),
      );
    }
    final values = Map<String, dynamic>.from(request['data']);
    final citizen = reliefRepository.account?['role'] == 'citizen';
    final isCompleted = _currentStatus == ReliefStatus.completed;
    final isCancelled = _currentStatus == ReliefStatus.cancelled;
    final isWaiting =
        _currentStatus == ReliefStatus.pending ||
        _currentStatus == ReliefStatus.waiting;
    final isInProgress =
        _currentStatus == ReliefStatus.inTransit ||
        _currentStatus == ReliefStatus.inProgress ||
        _currentStatus == ReliefStatus.assigned;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Chi tiết yêu cầu ${shortRequestId(widget.requestId)}',
        actions: [
          IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
        ],
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (request['isEmergency'] == true ||
                        values['isEmergency'] == true) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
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
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Mã: ${shortRequestId(widget.requestId)}',
                            style: AppTypography.cardTitle,
                          ),
                        ),
                        StatusChip(status: _currentStatus),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Tiếp nhận lúc: ${formatTimestamp(request['receivedAt'], seconds: true)}',
                      style: AppTypography.secondary,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Mức độ: ${values['urgency']}',
                      style: AppTypography.secondaryMedium.copyWith(
                        color: isCompleted
                            ? AppColors.success
                            : (isCancelled
                                  ? AppColors.textMuted
                                  : AppColors.danger),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Completed Notice Banner (If Completed)
              if (!citizen)
                const SizedBox.shrink()
              else if (isCompleted) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.successContainer,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.success.withOpacity(0.4),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.verified,
                        color: AppColors.success,
                        size: 26,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hỗ trợ thành công',
                              style: AppTypography.cardTitle.copyWith(
                                color: AppColors.success,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Yêu cầu đã hoàn thành. Bạn có thể xem lại nội dung và lịch sử xử lý.',
                              style: AppTypography.secondary,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // Progress Timeline
              Text('Tiến độ xử lý', style: AppTypography.sectionTitle),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: [
                    _buildTimelineStep(
                      title: 'Đã gửi yêu cầu',
                      subtitle: 'Yêu cầu đã được tiếp nhận',
                      time: formatTimestamp(request['receivedAt']),
                      isCompleted: true,
                      isCurrent: false,
                    ),
                    _buildTimelineStep(
                      title: 'Đội cứu hộ tiếp nhận',
                      subtitle: isCancelled
                          ? 'Bạn đã hủy yêu cầu'
                          : (isCompleted
                                ? 'Yêu cầu đã được đội tiếp nhận'
                                : (isInProgress
                                      ? 'Đã có đội phụ trách'
                                      : 'Đang chờ đội tiếp nhận')),
                      time: '--:--',
                      isCompleted: isCompleted || isInProgress || isCancelled,
                      isCurrent: isWaiting,
                    ),
                    _buildTimelineStep(
                      title: 'Đội cứu hộ tiếp cận',
                      subtitle: isCompleted
                          ? 'Yêu cầu đã hoàn thành'
                          : (isInProgress
                                ? 'Chưa có cập nhật thời điểm đến nơi'
                                : 'Chờ đội tiếp nhận'),
                      time: '--:--',
                      isCompleted: isCompleted,
                      isCurrent: isInProgress,
                    ),
                    _buildTimelineStep(
                      title: 'Hoàn thành hỗ trợ',
                      subtitle: isCompleted
                          ? 'Đã ghi nhận hoàn thành hỗ trợ'
                          : 'Bàn giao nhu yếu phẩm hoặc đưa người về nơi an toàn',
                      time: request['outcome']?['completedAt'] != null
                          ? formatTimestamp(
                              request['outcome']['completedAt']?.toString(),
                            )
                          : '--:--',
                      isCompleted: isCompleted,
                      isCurrent: false,
                      isLast: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              if (request['outcome'] != null ||
                  (request['completionEvidence'] as List? ?? []).isNotEmpty) ...[
                Text('Kết quả cứu trợ & Bằng chứng', style: AppTypography.sectionTitle),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (request['outcome'] case final Json outcome) ...[
                        if (outcome['teamName'] != null)
                          _buildInfoItem('Đội thực hiện:', outcome['teamName'].toString()),
                        if (outcome['completedAt'] != null)
                          _buildInfoItem(
                            'Thời gian hoàn thành:',
                            formatTimestamp(outcome['completedAt']?.toString(), seconds: true),
                          ),
                        if (outcome['peopleReached'] != null)
                          _buildInfoItem(
                            'Số người đã tiếp cận:',
                            '${outcome['peopleReached']} người',
                          ),
                        if ((outcome['deliveredItems'] as List? ?? []).isNotEmpty)
                          _buildInfoItem(
                            'Hàng cứu trợ đã bàn giao:',
                            (outcome['deliveredItems'] as List)
                                .map((d) => '${d['type']}: ${d['quantity']} ${d['unit'] ?? 'phần'}')
                                .join(', '),
                          ),
                        if ((outcome['notes'] ?? '').toString().isNotEmpty)
                          _buildInfoItem('Ghi chú kết quả:', outcome['notes'].toString()),
                      ],
                      if ((request['completionEvidence'] as List? ?? []).isNotEmpty) ...[
                        Text('Ảnh sau cứu trợ:', style: AppTypography.secondaryMedium),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final ev in request['completionEvidence'] as List)
                              RemoteEvidencePreview(id: ev['id'].toString()),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],

              if (request['feedback'] case final Json fb) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Phản hồi của bạn', style: AppTypography.cardTitle),
                      const SizedBox(height: 6),
                      Text(
                        '${fb['confirmedReceived'] == true ? 'Đã xác nhận nhận hỗ trợ' : 'Chưa xác nhận'}${fb['rating'] != null ? ' • ${fb['rating']}/5 sao' : ''}',
                        style: AppTypography.bodyMedium,
                      ),
                      if ((fb['comment'] ?? '').toString().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(fb['comment'].toString(), style: AppTypography.body),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // Request Details
              Text('Nội dung đã gửi', style: AppTypography.sectionTitle),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildInfoItem(
                      'Nhu cầu:',
                      (values['types'] as List).join(', '),
                    ),
                    _buildInfoItem('Số người:', '${values['people']} người'),
                    _buildInfoItem('Địa chỉ:', values['address']),
                    _buildInfoItem('Mốc nhận diện:', values['landmark']),
                    _buildInfoItem(
                      'Tọa độ đã xác nhận:',
                      '${values['latitude']}, ${values['longitude']}',
                    ),
                    _buildInfoItem(
                      'Người liên hệ:',
                      '${request['contact']['name']} - ${request['contact']['phone']}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              RequestReviewPanel(request: request, reload: _reload),
              // Context-sensitive Actions
              if (!citizen)
                const SizedBox.shrink()
              else if (isCompleted) ...[
                // When Completed: NEVER show Cancel button! Show feedback and home actions
                AppButton(
                  text: request['feedback'] == null
                      ? 'Xác nhận đã nhận & Phản hồi'
                      : 'Cập nhật phản hồi',
                  icon: Icons.star_rate,
                  onPressed: _showFeedbackDialog,
                ),
                const SizedBox(height: 10),
                AppButton(
                  text: 'Quay lại danh sách yêu cầu',
                  variant: AppButtonVariant.secondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ] else if (isInProgress) ...[
                // When In Progress / En Route: Can track rescue
                AppButton(
                  text: 'Theo dõi vị trí đội cứu hộ',
                  icon: Icons.map,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          C10TrackRescueScreen(requestId: widget.requestId),
                    ),
                  ),
                ),
              ] else if (isWaiting) ...[
                AppButton(
                  text: 'Chỉnh sửa yêu cầu',
                  icon: Icons.edit_outlined,
                  onPressed: _edit,
                ),
                const SizedBox(height: 10),
                // ONLY when waiting / pending can citizen cancel the request!
                AppButton(
                  text: 'Hủy yêu cầu cứu trợ này',
                  variant: AppButtonVariant.danger,
                  onPressed: _showCancelDialog,
                ),
              ] else ...[
                // Cancelled
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Text(
                      'Yêu cầu đã được hủy.',
                      style: AppTypography.bodyMedium.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimelineStep({
    required String title,
    required String subtitle,
    required String time,
    required bool isCompleted,
    required bool isCurrent,
    bool isLast = false,
  }) {
    Color iconColor = AppColors.border;
    IconData icon = Icons.circle_outlined;
    if (isCompleted) {
      iconColor = AppColors.success;
      icon = Icons.check_circle;
    } else if (isCurrent) {
      iconColor = AppColors.primary;
      icon = Icons.radio_button_checked;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            Icon(icon, color: iconColor, size: 24),
            if (!isLast)
              Container(
                width: 2,
                height: 48,
                color: isCompleted ? AppColors.success : AppColors.borderSubtle,
              ),
          ],
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(title, style: AppTypography.bodyMedium),
                    ),
                    Text(
                      time,
                      style: AppTypography.secondary.copyWith(fontSize: 14),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: AppTypography.secondary),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoItem(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTypography.secondaryMedium),
          const SizedBox(height: 2),
          Text(value, style: AppTypography.body),
        ],
      ),
    );
  }
}

class _FeedbackDialog extends StatefulWidget {
  const _FeedbackDialog({required this.requestId, this.existing});
  final String requestId;
  final Json? existing;

  @override
  State<_FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<_FeedbackDialog> {
  late bool _confirmedReceived = widget.existing?['confirmedReceived'] != false;
  late int? _rating = (widget.existing?['rating'] as num?)?.toInt();
  late final TextEditingController _commentCtrl = TextEditingController(
    text: (widget.existing?['comment'] ?? '').toString(),
  );

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Xác nhận & Phản hồi kết quả'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Tôi xác nhận đã nhận được hỗ trợ'),
            value: _confirmedReceived,
            onChanged: (v) => setState(() => _confirmedReceived = v),
          ),
          const SizedBox(height: 8),
          const Text('Đánh giá mức độ hài lòng (tùy chọn):'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 4,
            children: [
              for (var star = 1; star <= 5; star++)
                IconButton(
                  icon: Icon(
                    (_rating ?? 0) >= star ? Icons.star : Icons.star_border,
                    color: AppColors.warning,
                  ),
                  onPressed: () => setState(() => _rating = star),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _commentCtrl,
            maxLength: 1000,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Nhận xét của bạn (tùy chọn)',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          onPressed: () async {
            try {
              await reliefRepository.submitFeedback(
                widget.requestId,
                confirmedReceived: _confirmedReceived,
                rating: _rating,
                comment: _commentCtrl.text,
              );
              if (context.mounted) Navigator.pop(context, true);
            } catch (e) {
              if (context.mounted) showFailure(context, e);
            }
          },
          child: const Text('Gửi phản hồi'),
        ),
      ],
    );
  }
}
