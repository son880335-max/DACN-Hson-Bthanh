/**
 * Danh sách chính thức 34 đơn vị hành chính cấp tỉnh Việt Nam
 * theo Nghị quyết 202/2025/QH15 (6 thành phố trực thuộc Trung ương, 28 tỉnh),
 * mô hình chính quyền địa phương 2 cấp (Tỉnh/Thành phố – Xã/Phường).
 */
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

export type VietnamProvince = (typeof vietnamProvinces)[number];

