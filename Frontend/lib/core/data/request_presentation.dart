import '../widgets/status_chip.dart';
import 'request_draft.dart';

ReliefStatus stageStatus(String stage) => switch (stage) {
  'accepted' => ReliefStatus.assigned,
  'completed' => ReliefStatus.completed,
  'cancelled' => ReliefStatus.cancelled,
  _ => ReliefStatus.waiting,
};
Json requestCard(Json request) => {
  ...request,
  'title': (request['types'] as List? ?? []).join(', '),
  'needs': (request['types'] as List? ?? []).join(', '),
  'citizen': request['contact']?['name'] ?? '',
  'phone': request['contact']?['phone'] ?? '',
  'time': formatTimestamp(request['createdAt']),
  'isUrgent': request['urgency'] == 'Khẩn cấp',
  'isEmergency':
      request['isEmergency'] == true || request['data']?['isEmergency'] == true,
  'legalBasis':
      (request['legalBasis'] ?? request['data']?['legalBasis'] ?? 'consent')
          .toString(),
  'status': stageStatus(request['stage']),
  'distance': '',
  'tools': '',
};
String shortRequestId(String id) => id.length > 12 ? id.substring(0, 8) : id;
String formatTimestamp(String? value, {bool seconds = false}) {
  final time = DateTime.tryParse(value ?? '')?.toLocal();
  if (time == null) return 'Chưa có dữ liệu';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}${seconds ? ':${two(time.second)}' : ''} ${two(time.day)}/${two(time.month)}/${time.year}';
}

String requestFieldLabel(String field) =>
    const {
      'types': 'Loại hỗ trợ',
      'people': 'Số người',
      'elderly': 'Người cao tuổi',
      'children': 'Trẻ em',
      'disabled': 'Người khuyết tật',
      'special': 'Người cần chăm sóc đặc biệt',
      'specialNotes': 'Nội dung chăm sóc',
      'description': 'Mô tả tình trạng',
      'urgency': 'Mức độ khẩn cấp',
      'address': 'Địa chỉ',
      'landmark': 'Mốc nhận diện',
      'latitude': 'Vĩ độ',
      'longitude': 'Kinh độ',
      'locationSource': 'Cách xác định vị trí',
      'locationConfirmedAt': 'Thời điểm xác nhận vị trí',
      'clientActionAt': 'Thời điểm gửi',
      'isEmergency': 'Báo cáo khẩn cấp SOS',
      'legalBasis': 'Căn cứ pháp lý',
      'evidenceIds': 'Ảnh đính kèm',
    }[field] ??
    'Thông tin khác';

String dispatchStatusLabel(String status) => switch (status) {
  'waiting' => 'Chờ đội tiếp nhận',
  'accepted' => 'Đã có đội tiếp nhận',
  'travelling' => 'Đội đang di chuyển đến bạn',
  'arrived' => 'Đội đã đến hiện trường',
  'completed' => 'Đã hoàn thành cứu trợ',
  'cancelled' => 'Đã hủy yêu cầu',
  'invalid' => 'Yêu cầu không hợp lệ',
  _ => 'Đang cập nhật',
};

String dispatchEventLabel(String action) => switch (action) {
  'dispatch.claim' => 'Đội cứu hộ đã tiếp nhận yêu cầu',
  'dispatch.assign' => 'Điều phối viên đã phân công đội cứu hộ',
  'dispatch.progress.travelling' => 'Đội đang di chuyển đến hiện trường',
  'dispatch.progress.arrived' => 'Đội đã có mặt tại hiện trường',
  'dispatch.progress' => 'Đội đã cập nhật tiến độ tiếp cận',
  'dispatch.complete' => 'Đội đã hoàn thành cứu trợ',
  'dispatch.return' => 'Đội đã trả nhiệm vụ để điều phối đội khác',
  'dispatch.link' => 'Yêu cầu được gộp với yêu cầu cùng vị trí',
  _ => 'Cập nhật trạng thái cứu trợ',
};
