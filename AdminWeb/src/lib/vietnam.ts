export const vietnamProvinces = [
  'Thành phố Hà Nội',
  'Thành phố Hồ Chí Minh',
  'Thành phố Hải Phòng',
  'Thành phố Đà Nẵng',
  'Thành phố Cần Thơ',
  'Thành phố Huế',
  'Tỉnh Lai Châu',
  'Tỉnh Điện Biên',
  'Tỉnh Sơn La',
  'Tỉnh Cao Bằng',
  'Tỉnh Lạng Sơn',
  'Tỉnh Quảng Ninh',
  'Tỉnh Thanh Hóa',
  'Tỉnh Nghệ An',
  'Tỉnh Hà Tĩnh',
  'Tỉnh Lào Cai',
  'Tỉnh Tuyên Quang',
  'Tỉnh Thái Nguyên',
  'Tỉnh Phú Thọ',
  'Tỉnh Bắc Ninh',
  'Tỉnh Hưng Yên',
  'Tỉnh Ninh Bình',
  'Tỉnh Quảng Trị',
  'Tỉnh Quảng Ngãi',
  'Tỉnh Gia Lai',
  'Tỉnh Khánh Hòa',
  'Tỉnh Lâm Đồng',
  'Tỉnh Đắk Lắk',
  'Tỉnh Tây Ninh',
  'Tỉnh Đồng Nai',
  'Tỉnh Đồng Tháp',
  'Tỉnh Vĩnh Long',
  'Tỉnh An Giang',
  'Tỉnh Cà Mau',
] as const;

export const vietnamProvinceBounds: Record<
  string,
  { minLat: number; minLon: number; maxLat: number; maxLon: number }
> = {
  'Thành phố Hà Nội': { minLat: 20.53, minLon: 105.28, maxLat: 21.39, maxLon: 106.03 },
  'Thành phố Hồ Chí Minh': { minLat: 10.32, minLon: 106.35, maxLat: 11.48, maxLon: 107.60 },
  'Thành phố Hải Phòng': { minLat: 20.55, minLon: 106.15, maxLat: 21.18, maxLon: 107.12 },
  'Thành phố Đà Nẵng': { minLat: 15.20, minLon: 107.20, maxLat: 16.25, maxLon: 108.75 },
  'Thành phố Cần Thơ': { minLat: 9.24, minLon: 105.22, maxLat: 10.33, maxLon: 106.30 },
  'Thành phố Huế': { minLat: 15.99, minLon: 107.01, maxLat: 16.75, maxLon: 108.19 },
  'Tỉnh Lai Châu': { minLat: 21.68, minLon: 102.31, maxLat: 22.82, maxLon: 103.98 },
  'Tỉnh Điện Biên': { minLat: 20.90, minLon: 102.14, maxLat: 22.55, maxLon: 103.61 },
  'Tỉnh Sơn La': { minLat: 20.66, minLon: 103.18, maxLat: 22.04, maxLon: 105.03 },
  'Tỉnh Cao Bằng': { minLat: 22.35, minLon: 105.28, maxLat: 23.12, maxLon: 106.84 },
  'Tỉnh Lạng Sơn': { minLat: 21.31, minLon: 106.10, maxLat: 22.46, maxLon: 107.36 },
  'Tỉnh Quảng Ninh': { minLat: 20.71, minLon: 106.44, maxLat: 21.67, maxLon: 108.12 },
  'Tỉnh Thanh Hóa': { minLat: 19.31, minLon: 104.38, maxLat: 20.67, maxLon: 106.07 },
  'Tỉnh Nghệ An': { minLat: 18.55, minLon: 103.87, maxLat: 19.99, maxLon: 105.81 },
  'Tỉnh Hà Tĩnh': { minLat: 17.90, minLon: 105.11, maxLat: 18.76, maxLon: 106.51 },
  'Tỉnh Lào Cai': { minLat: 21.35, minLon: 103.52, maxLat: 22.84, maxLon: 105.09 },
  'Tỉnh Tuyên Quang': { minLat: 21.51, minLon: 104.33, maxLat: 23.39, maxLon: 105.61 },
  'Tỉnh Thái Nguyên': { minLat: 21.32, minLon: 105.47, maxLat: 22.74, maxLon: 106.25 },
  'Tỉnh Phú Thọ': { minLat: 20.30, minLon: 104.80, maxLat: 21.72, maxLon: 105.82 },
  'Tỉnh Bắc Ninh': { minLat: 20.97, minLon: 105.90, maxLat: 21.62, maxLon: 107.04 },
  'Tỉnh Hưng Yên': { minLat: 20.30, minLon: 105.89, maxLat: 20.99, maxLon: 106.66 },
  'Tỉnh Ninh Bình': { minLat: 19.90, minLon: 105.54, maxLat: 20.70, maxLon: 106.59 },
  'Tỉnh Quảng Trị': { minLat: 16.30, minLon: 105.61, maxLat: 18.09, maxLon: 107.43 },
  'Tỉnh Quảng Ngãi': { minLat: 13.88, minLon: 107.35, maxLat: 15.43, maxLon: 109.15 },
  'Tỉnh Gia Lai': { minLat: 13.03, minLon: 107.34, maxLat: 14.70, maxLon: 109.42 },
  'Tỉnh Khánh Hòa': { minLat: 11.30, minLon: 108.55, maxLat: 12.87, maxLon: 109.46 },
  'Tỉnh Lâm Đồng': { minLat: 10.55, minLon: 107.18, maxLat: 12.78, maxLon: 109.04 },
  'Tỉnh Đắk Lắk': { minLat: 12.16, minLon: 107.48, maxLat: 13.70, maxLon: 109.46 },
  'Tỉnh Tây Ninh': { minLat: 10.42, minLon: 105.51, maxLat: 11.78, maxLon: 106.67 },
  'Tỉnh Đồng Nai': { minLat: 10.58, minLon: 106.55, maxLat: 12.30, maxLon: 107.60 },
  'Tỉnh Đồng Tháp': { minLat: 10.17, minLon: 105.19, maxLat: 10.97, maxLon: 106.79 },
  'Tỉnh Vĩnh Long': { minLat: 9.54, minLon: 105.67, maxLat: 10.34, maxLon: 106.79 },
  'Tỉnh An Giang': { minLat: 9.45, minLon: 103.85, maxLat: 10.95, maxLon: 105.57 },
  'Tỉnh Cà Mau': { minLat: 8.56, minLon: 104.71, maxLat: 9.64, maxLon: 105.85 },
};

export const PERMISSION_LABELS: Record<string, string> = {
  'requests:read': 'Xem yêu cầu & thống kê',
  'requests:review': 'Xác minh & đánh dấu điểm nguy hiểm',
  'teams:manage': 'Duyệt / từ chối / đình chỉ đội cứu hộ',
  'accounts:manage': 'Cấp tài khoản, khóa & phân quyền',
  'settings:manage': 'Cấu hình danh mục, OTP & SMS',
  'audit:read': 'Xem nhật ký kiểm toán',
  'reports:export': 'Xuất báo cáo CSV / JSON',
};

export const STAGE_LABELS: Record<string, string> = {
  waiting: 'Đang chờ nhận',
  accepted: 'Đang cứu hộ',
  completed: 'Đã hoàn thành',
  cancelled: 'Đã hủy',
};

export const VERIFICATION_LABELS: Record<string, string> = {
  pending: 'Chờ xác minh',
  valid: 'Hợp lệ',
  needs_info: 'Cần bổ sung',
  invalid: 'Không hợp lệ',
};

export const TEAM_STATUS_LABELS: Record<string, string> = {
  pending: 'Chờ duyệt',
  approved: 'Đã duyệt',
  rejected: 'Từ chối',
  suspended: 'Tạm đình chỉ',
};

export const ROLE_LABELS: Record<string, string> = {
  admin: 'Quản trị viên',
  rescue: 'Đội cứu hộ',
  citizen: 'Người dân',
};

export function formatDateTime(iso?: string | null): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso;
  return new Intl.DateTimeFormat('vi-VN', {
    dateStyle: 'short',
    timeStyle: 'short',
  }).format(d);
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export function findProvinceForCoordinates(lat: number, lon: number): string {
  let best = '';
  let bestDist = Number.POSITIVE_INFINITY;
  for (const province of vietnamProvinces) {
    const b = vietnamProvinceBounds[province];
    if (b && lat >= b.minLat && lat <= b.maxLat && lon >= b.minLon && lon <= b.maxLon) {
      const cLat = (b.minLat + b.maxLat) / 2;
      const cLon = (b.minLon + b.maxLon) / 2;
      const d = (lat - cLat) ** 2 + (lon - cLon) ** 2;
      if (d < bestDist) {
        bestDist = d;
        best = province;
      }
    }
  }
  return best;
}
