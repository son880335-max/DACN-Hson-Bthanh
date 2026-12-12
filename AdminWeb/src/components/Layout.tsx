import { useState, type ReactNode } from 'react';
import { NavLink, useNavigate } from 'react-router-dom';
import {
  BarChart3,
  KeyRound,
  LayoutDashboard,
  ListChecks,
  LogOut,
  MapPin,
  Menu,
  Settings,
  ShieldCheck,
  UserPlus,
  Users,
  X,
} from 'lucide-react';
import { adminApi, ApiClientError } from '../lib/api';
import { PERMISSION_LABELS } from '../lib/vietnam';
import { useAuth } from './AuthProvider';

export function Layout({ children }: { children: ReactNode }) {
  const { actor, logout, hasPermission } = useAuth();
  const navigate = useNavigate();
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const [pwModalOpen, setPwModalOpen] = useState(false);
  const [currentPassword, setCurrentPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [pwError, setPwError] = useState<string | null>(null);
  const [pwSuccess, setPwSuccess] = useState(false);
  const [pwSaving, setPwSaving] = useState(false);

  const navItems = [
    { to: '/', label: 'Tổng quan', icon: LayoutDashboard, show: hasPermission('requests:read') },
    { to: '/requests', label: 'Yêu cầu cứu trợ', icon: ListChecks, show: hasPermission('requests:read') },
    { to: '/map', label: 'Bản đồ & Vùng ngập', icon: MapPin, show: true },
    { to: '/teams', label: 'Đội cứu hộ', icon: Users, show: hasPermission('requests:read') },
    { to: '/accounts', label: 'Tài khoản & Cấp TK', icon: UserPlus, show: hasPermission('requests:read') },
    { to: '/statistics', label: 'Thống kê & Báo cáo', icon: BarChart3, show: hasPermission('requests:read') },
    { to: '/settings', label: 'Hệ thống & Audit', icon: Settings, show: hasPermission('settings:manage') || hasPermission('audit:read') || hasPermission('requests:read') },
  ].filter(item => item.show);

  async function handleSignOut() {
    await logout();
    navigate('/login');
  }

  async function handleChangePassword(e: React.FormEvent) {
    e.preventDefault();
    setPwError(null);
    setPwSuccess(false);
    if (newPassword.length < 8) {
      setPwError('Mật khẩu mới cần ít nhất 8 ký tự.');
      return;
    }
    if (newPassword !== confirmPassword) {
      setPwError('Mật khẩu xác nhận không khớp.');
      return;
    }
    setPwSaving(true);
    try {
      await adminApi.changePassword(currentPassword, newPassword);
      setPwSuccess(true);
      setCurrentPassword('');
      setNewPassword('');
      setConfirmPassword('');
    } catch (err) {
      setPwError(err instanceof ApiClientError ? err.message : 'Không thể đổi mật khẩu.');
    } finally {
      setPwSaving(false);
    }
  }

  const sidebarContent = (
    <div className="flex h-full flex-col bg-slate-900 text-slate-100">
      <div className="flex items-center gap-3 border-b border-slate-800 px-5 py-4">
        <img src="/app_logo.png" alt="Logo Hội Cứu Trợ" className="h-10 w-10 rounded-xl bg-white p-1 object-contain" />
        <div className="min-w-0">
          <div className="truncate text-sm font-bold text-white">Cứu Trợ Lũ Lụt</div>
          <div className="truncate text-xs text-teal-300">Cổng Điều Phối Quản Trị</div>
        </div>
      </div>

      <nav className="flex-1 space-y-1 overflow-y-auto px-3 py-4">
        {navItems.map(item => {
          const Icon = item.icon;
          return (
            <NavLink
              key={item.to}
              to={item.to}
              end={item.to === '/'}
              onClick={() => setSidebarOpen(false)}
              className={({ isActive }) =>
                `flex items-center gap-3 rounded-xl px-3.5 py-2.5 text-sm font-medium transition ${
                  isActive
                    ? 'bg-teal-600 text-white shadow-xs'
                    : 'text-slate-300 hover:bg-slate-800 hover:text-white'
                }`
              }
            >
              <Icon className="h-4 w-4 shrink-0" />
              <span className="truncate">{item.label}</span>
            </NavLink>
          );
        })}
      </nav>

      <div className="border-t border-slate-800 p-4">
        <div className="rounded-xl bg-slate-800/70 p-3">
          <div className="flex items-center gap-2 text-xs font-semibold text-teal-300">
            <ShieldCheck className="h-4 w-4" />
            <span>Quản trị viên</span>
          </div>
          <div className="mt-1 truncate text-sm font-semibold text-white">{actor?.displayName}</div>
          <div className="truncate text-xs text-slate-400">{actor?.email || actor?.phone}</div>
          <div className="mt-2 flex flex-wrap gap-1">
            {(actor?.permissions ?? []).slice(0, 3).map(p => (
              <span key={p} title={PERMISSION_LABELS[p] ?? p} className="rounded bg-slate-700 px-1.5 py-0.5 text-[10px] text-slate-200">
                {p}
              </span>
            ))}
            {(actor?.permissions?.length ?? 0) > 3 && (
              <span className="rounded bg-slate-700 px-1.5 py-0.5 text-[10px] text-slate-300">
                +{(actor?.permissions?.length ?? 0) - 3}
              </span>
            )}
          </div>
        </div>
        <div className="mt-3 flex gap-2">
          <button
            type="button"
            onClick={() => {
              setPwError(null);
              setPwSuccess(false);
              setPwModalOpen(true);
            }}
            className="flex flex-1 items-center justify-center gap-1.5 rounded-lg border border-slate-700 px-2.5 py-2 text-xs font-medium text-slate-200 hover:bg-slate-800"
          >
            <KeyRound className="h-3.5 w-3.5" />
            Đổi MK
          </button>
          <button
            type="button"
            onClick={handleSignOut}
            className="flex flex-1 items-center justify-center gap-1.5 rounded-lg bg-red-600/20 px-2.5 py-2 text-xs font-medium text-red-200 hover:bg-red-600/30"
          >
            <LogOut className="h-3.5 w-3.5" />
            Đăng xuất
          </button>
        </div>
      </div>
    </div>
  );

  return (
    <div className="flex min-h-screen bg-slate-50">
      <aside className="hidden w-64 shrink-0 lg:block">{sidebarContent}</aside>

      {sidebarOpen && (
        <div className="fixed inset-0 z-40 flex lg:hidden">
          <div className="fixed inset-0 bg-slate-900/50" onClick={() => setSidebarOpen(false)} />
          <div className="relative z-10 w-64 max-w-[80vw]">{sidebarContent}</div>
          <button
            type="button"
            onClick={() => setSidebarOpen(false)}
            className="relative z-10 m-3 h-10 w-10 rounded-full bg-white p-2 text-slate-700 shadow-lg"
            aria-label="Đóng menu"
          >
            <X className="h-6 w-6" />
          </button>
        </div>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-20 flex items-center justify-between border-b border-slate-200 bg-white/95 px-4 py-3 backdrop-blur lg:hidden">
          <button
            type="button"
            onClick={() => setSidebarOpen(true)}
            className="inline-flex items-center gap-2 rounded-lg border border-slate-200 px-3 py-1.5 text-sm font-medium text-slate-700"
          >
            <Menu className="h-4 w-4" />
            Menu
          </button>
          <div className="text-sm font-bold text-slate-800">Cổng Quản Trị Cứu Trợ</div>
          <div className="w-12" />
        </header>

        <main className="mx-auto w-full max-w-7xl flex-1 p-4 sm:p-6">{children}</main>
      </div>

      {pwModalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl bg-white p-6 shadow-xl">
            <div className="flex items-center justify-between">
              <h2 className="text-lg font-bold text-slate-900">Đổi mật khẩu quản trị</h2>
              <button type="button" onClick={() => setPwModalOpen(false)} className="text-slate-400 hover:text-slate-600">
                <X className="h-5 w-5" />
              </button>
            </div>
            <form onSubmit={handleChangePassword} className="mt-4 space-y-3">
              {pwError && <div className="rounded-lg bg-red-50 px-3 py-2 text-sm text-red-700">{pwError}</div>}
              {pwSuccess && (
                <div className="rounded-lg bg-emerald-50 px-3 py-2 text-sm text-emerald-800">
                  Đã cập nhật mật khẩu và thu hồi các phiên đăng nhập khác.
                </div>
              )}
              <div>
                <label className="mb-1 block text-xs font-semibold text-slate-700">Mật khẩu hiện tại</label>
                <input
                  type="password"
                  required
                  value={currentPassword}
                  onChange={e => setCurrentPassword(e.target.value)}
                  className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-semibold text-slate-700">Mật khẩu mới (tối thiểu 8 ký tự)</label>
                <input
                  type="password"
                  required
                  minLength={8}
                  value={newPassword}
                  onChange={e => setNewPassword(e.target.value)}
                  className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
                />
              </div>
              <div>
                <label className="mb-1 block text-xs font-semibold text-slate-700">Nhập lại mật khẩu mới</label>
                <input
                  type="password"
                  required
                  value={confirmPassword}
                  onChange={e => setConfirmPassword(e.target.value)}
                  className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
                />
              </div>
              <div className="flex justify-end gap-2 pt-2">
                <button
                  type="button"
                  onClick={() => setPwModalOpen(false)}
                  className="rounded-xl border border-slate-200 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
                >
                  Đóng
                </button>
                <button
                  type="submit"
                  disabled={pwSaving}
                  className="rounded-xl bg-teal-700 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50"
                >
                  {pwSaving ? 'Đang lưu...' : 'Cập nhật mật khẩu'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
