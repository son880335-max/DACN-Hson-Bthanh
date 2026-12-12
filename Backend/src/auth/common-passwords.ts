import { ApiError } from '../common/errors.js';

export const commonPasswords = new Set([
  '12345678',
  '123456789',
  '1234567890',
  '12345678901',
  'password',
  'password1',
  'password123',
  'admin123',
  'admin1234',
  'adminadmin',
  'qwertyui',
  'qwertyuiop',
  '11111111',
  '00000000',
  '123123123',
  'abc12345',
  'iloveyou',
  'sunshine',
  'princess',
  'football',
  'monkey12',
  'charlie1',
  'aa123456',
  '12344321',
  '66666666',
  '88888888',
  '99999999',
  'welcome1',
  'letmein1',
  'starwars',
  'freedom1',
  'trustno1',
  'dragon12',
  'master12',
  'whatever',
  'shadow12',
  'superman',
  'michael1',
  'jessica1',
  'default1',
  'baomat123',
  'matkhau1',
  'cuutro123',
  'nguoidan',
  'matkhau123',
  '1234567a',
  'pass1234',
  'test1234',
  'demo1234',
  '12345678a',
  '12345678b',
  '12345678c',
  'root1234',
]);

export function validatePassword(password: string, phone?: string, rawPhone?: string, email?: string) {
  if (password.length < 8) {
    throw new ApiError(422, 'WEAK_PASSWORD', 'Mật khẩu phải có ít nhất 8 ký tự.');
  }
  if (phone) {
    const cleanPhone = phone.replace(/\D/g, '');
    const cleanRaw = rawPhone?.replace(/\D/g, '');
    const cleanPass = password.replace(/\D/g, '');
    if (
      password === phone ||
      (cleanPhone.length >= 8 && (password === cleanPhone || cleanPass === cleanPhone)) ||
      (cleanRaw && cleanRaw.length >= 8 && (password === cleanRaw || cleanPass === cleanRaw))
    ) {
      throw new ApiError(422, 'WEAK_PASSWORD', 'Mật khẩu không được trùng với số điện thoại.');
    }
  }
  if (email) {
    const lowerEmail = email.trim().toLowerCase();
    const localPart = lowerEmail.split('@')[0] ?? '';
    const lowerPass = password.trim().toLowerCase();
    if (lowerPass === lowerEmail || (localPart.length >= 6 && lowerPass === localPart)) {
      throw new ApiError(422, 'WEAK_PASSWORD', 'Mật khẩu không được trùng với địa chỉ email.');
    }
  }
  if (commonPasswords.has(password.toLowerCase())) {
    throw new ApiError(422, 'WEAK_PASSWORD', 'Mật khẩu quá phổ biến. Vui lòng chọn mật khẩu an toàn hơn.');
  }
}
