import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/support_contact.dart';

class C21DataPrivacyScreen extends StatelessWidget {
  const C21DataPrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppHeader(
        title: 'Thông tin sử dụng dữ liệu',
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Bảo vệ thông tin cá nhân',
              style: AppTypography.sectionTitle,
            ),
            const SizedBox(height: 8),
            Text(
              'Ứng dụng chỉ thu thập những thông tin tối thiểu cần thiết để đội cứu hộ liên hệ và đến đúng vị trí của bạn kịp thời.',
              style: AppTypography.body,
            ),
            const SizedBox(height: 20),
            _buildCard(
              title: '1. Số điện thoại & Họ tên',
              icon: Icons.phone_android,
              content:
                  'Dùng để xác nhận tài khoản và giúp đội cứu hộ gọi liên lạc trực tiếp khi tiếp nhận nhiệm vụ. Số điện thoại được ẩn khỏi danh sách công khai.',
            ),
            const SizedBox(height: 16),
            _buildCard(
              title: '2. Vị trí GPS & Địa chỉ',
              icon: Icons.location_on_outlined,
              content:
                  'Tọa độ chỉ dùng để xác định điểm cần hỗ trợ. Khi chưa có đội nhận nhiệm vụ, vị trí chỉ hiển thị ở mức khu vực gần đúng và được xóa khỏi bộ nhớ tạm thiết bị cứu hộ sau khi hoàn thành.',
            ),
            const SizedBox(height: 16),
            _buildCard(
              title: '3. Ảnh hiện trường',
              icon: Icons.camera_alt_outlined,
              content:
                  'Ảnh chụp là tùy chọn giúp đội cứu hộ nắm nhanh tình trạng ngập lụt và chuẩn bị phương tiện phù hợp, không chia sẻ công khai.',
            ),
            const SizedBox(height: 16),
            _buildCard(
              title: '4. Quyền chỉnh sửa & Xóa tài khoản',
              icon: Icons.verified_user_outlined,
              content:
                  'Bạn có thể cập nhật yêu cầu trước khi đội cứu hộ tiếp nhận, tắt thông báo bất kỳ lúc nào hoặc xóa tài khoản trong mục Tài khoản cá nhân khi không còn yêu cầu đang mở.',
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.primaryContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: Text(
                'Mọi thắc mắc hoặc góp ý kỹ thuật vui lòng gửi về $teamSupportEmail.',
                style: AppTypography.secondaryMedium.copyWith(
                  color: AppColors.primaryDark,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard({
    required String title,
    required IconData icon,
    required String content,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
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
              Icon(icon, color: AppColors.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: AppTypography.cardTitle),
              ),
            ],
          ),
          const Divider(height: 16, color: AppColors.borderSubtle),
          Text(content, style: AppTypography.body),
        ],
      ),
    );
  }
}
