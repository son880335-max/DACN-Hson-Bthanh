import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
const operationUuid = Uuid();

class RequestDraft {
  RequestDraft({
    Json? values,
    this.requestId,
    this.revision,
    List<Json>? photos,
  }) : values =
           values ??
           {
             'types': <String>[],
             'people': 1,
             'elderly': 0,
             'children': 0,
             'disabled': 0,
             'special': 0,
             'specialNotes': '',
             'description': '',
             'urgency': 'Cao',
             'address': '',
             'landmark': '',
             'isEmergency': false,
             'legalBasis': 'consent',
             'evidenceIds': <String>[],
           },
       photos = photos ?? [];
  final Json values;
  final List<Json> photos;
  final String? requestId;
  final int? revision;
  Json toJson() => {
    'values': values,
    'photos': photos,
    'requestId': requestId,
    'revision': revision,
  };
  factory RequestDraft.fromJson(Json json) {
    final raw = Map<String, dynamic>.from(json['values'] as Map);
    return RequestDraft(
      values: {
        'isEmergency': false,
        'legalBasis': 'consent',
        ...raw,
      },
      requestId: json['requestId'],
      revision: json['revision'],
      photos: (json['photos'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
  }
  factory RequestDraft.fromRequest(Json request) {
    final raw = Map<String, dynamic>.from(request['data'] as Map);
    return RequestDraft(
      values: {
        'isEmergency': request['isEmergency'] == true,
        'legalBasis': (request['legalBasis'] ?? 'consent').toString(),
        ...raw,
      },
      requestId: request['id'],
      revision: request['revision'],
    );
  }
  static const defaultReliefTypes = [
    'Sơ tán',
    'Thực phẩm',
    'Nước uống',
    'Thuốc men',
    'Cứu hộ',
  ];
  static const defaultUrgencyLevels = ['Khẩn cấp', 'Cao', 'Trung bình'];

  String? validate({
    bool location = true,
    List<String>? allowedTypes,
    List<String>? allowedUrgencies,
  }) {
    final types = allowedTypes ?? defaultReliefTypes;
    final urgencies = allowedUrgencies ?? defaultUrgencyLevels;
    final selected = values['types'];
    if (selected is! List || selected.isEmpty) {
      return 'Chọn ít nhất một loại hỗ trợ.';
    }
    if (selected.any((v) => !types.contains(v)) ||
        selected.toSet().length != selected.length) {
      return 'Chọn loại hỗ trợ trong danh sách, không chọn trùng.';
    }
    final people = values['people'];
    if (people is! int || people < 1 || people > 5000) {
      return 'Nhập số người cần hỗ trợ từ 1 đến 5000.';
    }
    var prioritySum = 0;
    for (final key in ['elderly', 'children', 'disabled', 'special']) {
      final count = values[key];
      if (count is! int || count < 0 || count > people) {
        return 'Số người trong mỗi nhóm phải từ 0 đến tổng số người cần hỗ trợ.';
      }
      prioritySum += count;
    }
    if (prioritySum > people) {
      return 'Tổng số người trong các nhóm ưu tiên ($prioritySum) không được vượt quá tổng số người cần hỗ trợ ($people).';
    }
    final isEmergency = values['isEmergency'] == true;
    final legalBasis = (values['legalBasis'] ?? 'consent').toString();
    if (!['consent', 'vital_interest'].contains(legalBasis)) {
      return 'Căn cứ pháp lý xử lý dữ liệu chưa hợp lệ.';
    }
    final description = values['description'];
    if (description is! String ||
        (!isEmergency && description.trim().isEmpty) ||
        description.trim().length > 4000) {
      return 'Nhập mô tả tình trạng, tối đa 4000 ký tự.';
    }
    if (!urgencies.contains(values['urgency'])) {
      return 'Chọn mức độ khẩn cấp trong danh sách.';
    }
    for (final entry in {
      'specialNotes': 2000,
      'address': 1000,
      'landmark': 2000,
    }.entries) {
      final value = values[entry.key];
      if (value is! String || value.trim().length > entry.value) {
        return 'Thông tin nhập quá dài. Hãy rút gọn trước khi tiếp tục.';
      }
    }
    if (location) {
      if (values['latitude'] is! num ||
          values['longitude'] is! num ||
          values['locationConfirmedAt'] == null) {
        return 'Lấy GPS hoặc ghim và xác nhận vị trí trước khi gửi.';
      }
      if (!(values['latitude'] as num).isFinite ||
          !(values['longitude'] as num).isFinite ||
          values['latitude'] < -90 ||
          values['latitude'] > 90 ||
          values['longitude'] < -180 ||
          values['longitude'] > 180) {
        return 'Tọa độ chưa hợp lệ.';
      }
      if (!['gps', 'pin'].contains(values['locationSource']) ||
          DateTime.tryParse(values['locationConfirmedAt'].toString()) == null) {
        return 'Xác nhận lại vị trí trước khi tiếp tục.';
      }
      if ((values['address'] as String).trim().isEmpty &&
          (values['landmark'] as String).trim().isEmpty) {
        return 'Nhập địa chỉ hoặc hướng dẫn nhận diện địa điểm.';
      }
    }
    return null;
  }
}
