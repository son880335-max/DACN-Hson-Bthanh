import { useCallback, useEffect, useState } from 'react';
import {
  Check,
  Copy,
  Eye,
  EyeOff,
  KeyRound,
  Lock,
  RefreshCw,
  Search,
  ShieldCheck,
  Sparkles,
  Unlock,
  UserPlus,
  X,
} from 'lucide-react';
import { useAuth } from '../components/AuthProvider';
import { PaginationBar } from '../components/PaginationBar';
import { StatusBadge } from '../components/StatusBadge';
import { adminApi, ApiClientError } from '../lib/api';
import { formatDateTime, PERMISSION_LABELS, ROLE_LABELS, vietnamProvinces } from '../lib/vietnam';
import { ADMIN_PERMISSIONS, type ManagedAccount, type Role } from '../types/api';

function generateStrongPassword(): string {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789@#%';
  const bytes = new Uint8Array(14);
  crypto.getRandomValues(bytes);
  return Array.from(bytes, b => chars[b % chars.length]).join('');
}

export function AccountsPage() {
  const { actor, hasPermission } = useAuth();
  const canManage = hasPermission('accounts:manage');

  const [items, setItems] = useState<ManagedAccount[]>([]);
  const [total, setTotal] = useState<number | null>(null);
  const [cursorStack, setCursorStack] = useState<(string | undefined)[]>([undefined]);
  const [nextCursor, setNextCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const [roleFilter, setRoleFilter] = useState<string>('');
  const [searchInput, setSearchInput] = useState('');
  const [searchQuery, setSearchQuery] = useState('');

  // Modal cấp tài khoản mới
  const [createOpen, setCreateOpen] = useState(false);
  const [newRole, setNewRole] = useState<Role>('rescue');
  const [newDisplayName, setNewDisplayName] = useState('');
  const [newEmail, setNewEmail] = useState('');
  const [newPhone, setNewPhone] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [showNewPassword, setShowNewPassword] = useState(false);
  const [newReason, setNewReason] = useState('');
  const [newPerms, setNewPerms] = useState<string[]>(['requests:read', 'requests:review', 'teams:manage']);
  const [teamProvince, setTeamProvince] = useState<string>(vietnamProvinces[0]);
  const [teamName, setTeamName] = useState('');
  const [teamLeader, setTeamLeader] = useState('');
  const [teamMembers, setTeamMembers] = useState('5');
  const [teamVehicles, setTeamVehicles] = useState('');
  const [teamApproved, setTeamApproved] = useState(true);
  const [creating, setCreating] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);

  // Tóm tắt sau khi cấp (hiển thị 1 lần để Admin copy gửi người nhận)
  const [createdSummary, setCreatedSummary] = useState<{
    displayName: string;
    role: string;
    identifier: string;
    password: string;
  } | null>(null);
  const [copied, setCopied] = useState(false);

  // Modal phân quyền Admin
  const [permTarget, setPermTarget] = useState<ManagedAccount | null>(null);
  const [permSelection, setPermSelection] = useState<string[]>([]);
  const [permSaving, setPermSaving] = useState(false);

  // Modal khóa/mở khóa
  const [lockTarget, setLockTarget] = useState<ManagedAccount | null>(null);
  const [lockReason, setLockReason] = useState('');
  const [lockSaving, setLockSaving] = useState(false);

  const loadPage = useCallback(
    async (before?: string, stackOverride?: (string | undefined)[]) => {
      setLoading(true);
      setError(null);
      try {
        const res = await adminApi.listAccounts({
          role: roleFilter || undefined,
          search: searchQuery || undefined,
          before,
        });
        setItems(res.items);
        setNextCursor(res.nextCursor);
        setTotal(res.total ?? null);
        if (stackOverride) setCursorStack(stackOverride);
      } catch (err) {
        setError(err instanceof ApiClientError ? err.message : 'Chưa tải được danh sách tài khoản.');
      } finally {
        setLoading(false);
      }
    },
    [roleFilter, searchQuery],
  );

  useEffect(() => {
    void loadPage(undefined, [undefined]);
  }, [loadPage]);

  function openCreateModal() {
    setFormError(null);
    setNewDisplayName('');
    setNewEmail('');
    setNewPhone('');
    setNewPassword(generateStrongPassword());
    setShowNewPassword(true);
    setNewReason('');
    setNewPerms(['requests:read', 'requests:review', 'teams:manage']);
    setTeamName('');
    setTeamLeader('');
    setTeamMembers('5');
    setTeamVehicles('');
    setTeamApproved(true);
    setCreateOpen(true);
  }

  async function handleProvision(e: React.FormEvent) {
    e.preventDefault();
    setFormError(null);
    setCreating(true);
    try {
      const created = await adminApi.provisionAccount({
        role: newRole,
        displayName: newDisplayName.trim(),
        phone: newPhone.trim() || undefined,
        email: newEmail.trim() || undefined,
        password: newPassword,
        permissions: newRole === 'admin' ? newPerms : undefined,
        reason: newReason.trim() || undefined,
        team:
          newRole === 'rescue'
            ? {
                teamName: teamName.trim() || undefined,
                leaderName: teamLeader.trim() || undefined,
                province: teamProvince,
                memberCount: Number(teamMembers) || 1,
                vehicles: teamVehicles.trim(),
                approved: teamApproved,
              }
            : undefined,
      });

      setCreateOpen(false);
      setCreatedSummary({
        displayName: created.displayName,
        role: ROLE_LABELS[created.role] ?? created.role,
        identifier: created.email || created.phone || '',
        password: newPassword,
      });
      setNewPassword('');
      await loadPage(undefined, [undefined]);
    } catch (err) {
      setFormError(err instanceof ApiClientError ? err.message : 'Không cấp được tài khoản.');
    } finally {
      setCreating(false);
    }
  }

  async function handleSavePermissions() {
    if (!permTarget) return;
    setPermSaving(true);
    setError(null);
    try {
      await adminApi.updateAccountPermissions(
        permTarget.id,
        permSelection,
        'Cập nhật phân quyền trên Web Admin',
      );
      setPermTarget(null);
      await loadPage(cursorStack[cursorStack.length - 1]);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không cập nhật được phân quyền.');
    } finally {
      setPermSaving(false);
    }
  }

  async function handleConfirmLock(e: React.FormEvent) {
    e.preventDefault();
    if (!lockTarget) return;
    setLockSaving(true);
    setError(null);
    try {
      if (lockTarget.locked) {
        await adminApi.unlockAccount(lockTarget.id, lockReason.trim() || 'Mở khóa bởi quản trị viên');
      } else {
        await adminApi.lockAccount(lockTarget.id, lockReason.trim());
      }
      setLockTarget(null);
      setLockReason('');
      await loadPage(cursorStack[cursorStack.length - 1]);
    } catch (err) {
      setError(err instanceof ApiClientError ? err.message : 'Không thay đổi được trạng thái khóa.');
    } finally {
      setLockSaving(false);
    }
  }

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold text-slate-900">Quản lý & Cấp tài khoản</h1>
          <p className="text-sm text-slate-500">
            Cấp mới tài khoản Quản trị viên, Đội cứu hộ hoặc Người dân; phân quyền và khóa/mở khóa tài khoản (50 mục/trang).
          </p>
        </div>
        <div className="flex gap-2">
          <button
            type="button"
            onClick={() => loadPage(cursorStack[cursorStack.length - 1])}
            className="inline-flex items-center gap-2 rounded-xl border border-slate-200 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50"
          >
            <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
            Làm mới
          </button>
          {canManage && (
            <button
              type="button"
              onClick={openCreateModal}
              className="inline-flex items-center gap-2 rounded-xl bg-teal-700 px-4 py-2 text-sm font-semibold text-white shadow-xs hover:bg-teal-800"
            >
              <UserPlus className="h-4 w-4" />
              Cấp tài khoản mới
            </button>
          )}
        </div>
      </div>

      <div className="flex flex-wrap items-center gap-3 rounded-2xl border border-slate-200 bg-white p-3.5 shadow-xs">
        <form
          onSubmit={e => {
            e.preventDefault();
            setSearchQuery(searchInput);
          }}
          className="flex min-w-[240px] flex-1 gap-2"
        >
          <div className="relative flex-1">
            <Search className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-slate-400" />
            <input
              type="text"
              placeholder="Tìm theo tên, email hoặc SĐT..."
              value={searchInput}
              onChange={e => setSearchInput(e.target.value)}
              className="w-full rounded-xl border border-slate-200 py-2 pr-3 pl-9 text-sm focus:border-teal-600 focus:outline-none"
            />
          </div>
          <button type="submit" className="rounded-xl bg-slate-900 px-4 py-2 text-xs font-semibold text-white">
            Tìm kiếm
          </button>
        </form>

        <div className="flex flex-wrap gap-1.5">
          {[
            { id: '', label: 'Tất cả vai trò' },
            { id: 'admin', label: 'Quản trị viên' },
            { id: 'rescue', label: 'Đội cứu hộ' },
            { id: 'citizen', label: 'Người dân' },
          ].map(tab => (
            <button
              key={tab.id || 'all'}
              type="button"
              onClick={() => setRoleFilter(tab.id)}
              className={`rounded-lg px-3 py-1.5 text-xs font-semibold ${
                roleFilter === tab.id ? 'bg-teal-700 text-white' : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
              }`}
            >
              {tab.label}
            </button>
          ))}
        </div>
      </div>

      {error && <div className="rounded-xl bg-red-50 px-4 py-3 text-sm text-red-700">{error}</div>}

      <div className="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-xs">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="bg-slate-50 text-xs uppercase text-slate-500">
              <tr>
                <th className="px-4 py-3">Tài khoản</th>
                <th className="px-4 py-3">Vai trò</th>
                <th className="px-4 py-3">Trạng thái & Quyền</th>
                <th className="px-4 py-3">Ngày tạo</th>
                {canManage && <th className="px-4 py-3 text-right">Thao tác</th>}
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {items.length === 0 ? (
                <tr>
                  <td colSpan={canManage ? 5 : 4} className="px-4 py-10 text-center text-slate-400">
                    {loading ? 'Đang tải...' : 'Không tìm thấy tài khoản nào.'}
                  </td>
                </tr>
              ) : (
                items.map(acc => {
                  const isSelf = acc.id === actor?.id;
                  return (
                    <tr key={acc.id} className="hover:bg-slate-50/80">
                      <td className="px-4 py-3">
                        <div className="font-semibold text-slate-900">
                          {acc.displayName} {isSelf && <span className="text-xs font-normal text-teal-700">(Bạn)</span>}
                        </div>
                        <div className="text-xs text-slate-500">
                          {[acc.email, acc.phone].filter(Boolean).join(' • ') || '—'}
                        </div>
                      </td>
                      <td className="px-4 py-3">
                        <StatusBadge
                          label={ROLE_LABELS[acc.role] ?? acc.role}
                          tone={acc.role === 'admin' ? 'indigo' : acc.role === 'rescue' ? 'teal' : 'slate'}
                        />
                      </td>
                      <td className="px-4 py-3 text-xs">
                        <div className="flex flex-wrap items-center gap-1.5">
                          <StatusBadge label={acc.locked ? 'Đang bị khóa' : 'Đang hoạt động'} tone={acc.locked ? 'red' : 'emerald'} />
                          {acc.role === 'rescue' && (
                            <StatusBadge label={acc.teamApproved ? 'Đội đã duyệt' : 'Chưa duyệt đội'} tone={acc.teamApproved ? 'teal' : 'amber'} />
                          )}
                          {acc.role === 'admin' && (
                            <span className="text-slate-500">{acc.permissions.length} quyền</span>
                          )}
                        </div>
                      </td>
                      <td className="whitespace-nowrap px-4 py-3 text-xs text-slate-500">{formatDateTime(acc.createdAt)}</td>
                      {canManage && (
                        <td className="px-4 py-3 text-right">
                          <div className="inline-flex gap-1.5">
                            {acc.role === 'admin' && (
                              <button
                                type="button"
                                onClick={() => {
                                  setPermTarget(acc);
                                  setPermSelection(acc.permissions);
                                }}
                                className="inline-flex items-center gap-1 rounded-lg border border-slate-200 px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
                              >
                                <KeyRound className="h-3.5 w-3.5" />
                                Phân quyền
                              </button>
                            )}
                            {!isSelf && (
                              <button
                                type="button"
                                onClick={() => {
                                  setLockTarget(acc);
                                  setLockReason('');
                                }}
                                className={`inline-flex items-center gap-1 rounded-lg px-2.5 py-1 text-xs font-semibold ${
                                  acc.locked
                                    ? 'bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
                                    : 'bg-red-50 text-red-700 hover:bg-red-100'
                                }`}
                              >
                                {acc.locked ? <Unlock className="h-3.5 w-3.5" /> : <Lock className="h-3.5 w-3.5" />}
                                {acc.locked ? 'Mở khóa' : 'Khóa'}
                              </button>
                            )}
                          </div>
                        </td>
                      )}
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>
      </div>

      <PaginationBar
        currentPage={cursorStack.length}
        currentCount={items.length}
        totalCount={total}
        hasPrevious={cursorStack.length > 1}
        hasNext={nextCursor !== null}
        loading={loading}
        onPrevious={() => {
          const prev = cursorStack.slice(0, -1);
          void loadPage(prev[prev.length - 1], prev);
        }}
        onNext={() => {
          if (!nextCursor) return;
          void loadPage(nextCursor, [...cursorStack, nextCursor]);
        }}
      />

      {/* Modal Cấp tài khoản mới */}
      {createOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="max-h-[92vh] w-full max-w-xl overflow-y-auto rounded-2xl bg-white p-6 shadow-xl">
            <div className="flex items-center justify-between border-b border-slate-100 pb-3">
              <h2 className="flex items-center gap-2 text-lg font-bold text-slate-900">
                <UserPlus className="h-5 w-5 text-teal-700" />
                Cấp tài khoản mới
              </h2>
              <button type="button" onClick={() => setCreateOpen(false)} className="text-slate-400 hover:text-slate-600">
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleProvision} className="mt-4 space-y-4 text-sm">
              {formError && <div className="rounded-xl bg-red-50 px-3.5 py-2.5 text-sm text-red-700">{formError}</div>}

              <div>
                <label className="mb-1.5 block text-xs font-bold uppercase text-slate-600">Loại tài khoản</label>
                <div className="grid grid-cols-3 gap-2">
                  {[
                    { id: 'rescue', label: 'Đội cứu hộ' },
                    { id: 'admin', label: 'Quản trị viên' },
                    { id: 'citizen', label: 'Người dân' },
                  ].map(r => (
                    <button
                      key={r.id}
                      type="button"
                      onClick={() => setNewRole(r.id as Role)}
                      className={`rounded-xl border px-3 py-2 text-xs font-semibold transition ${
                        newRole === r.id
                          ? 'border-teal-700 bg-teal-700 text-white'
                          : 'border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
                      }`}
                    >
                      {r.label}
                    </button>
                  ))}
                </div>
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <div className="sm:col-span-2">
                  <label className="mb-1 block text-xs font-semibold text-slate-700">Tên hiển thị / Đơn vị *</label>
                  <input
                    type="text"
                    required
                    minLength={2}
                    maxLength={80}
                    placeholder={newRole === 'rescue' ? 'vd: Đội Xuồng Máy Cứu Hộ 02' : 'vd: Nguyễn Văn A'}
                    value={newDisplayName}
                    onChange={e => setNewDisplayName(e.target.value)}
                    className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
                  />
                </div>

                <div>
                  <label className="mb-1 block text-xs font-semibold text-slate-700">
                    Số điện thoại {newRole !== 'admin' ? '*' : '(tùy chọn)'}
                  </label>
                  <input
                    type="tel"
                    required={newRole !== 'admin'}
                    placeholder="vd: 0912345678"
                    value={newPhone}
                    onChange={e => setNewPhone(e.target.value)}
                    className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
                  />
                </div>

                <div>
                  <label className="mb-1 block text-xs font-semibold text-slate-700">
                    Email {newRole === 'admin' && !newPhone.trim() ? '*' : '(tùy chọn)'}
                  </label>
                  <input
                    type="email"
                    placeholder="vd: canbo@cuutro.vn"
                    value={newEmail}
                    onChange={e => setNewEmail(e.target.value)}
                    className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
                  />
                </div>

                <div className="sm:col-span-2">
                  <div className="mb-1 flex items-center justify-between">
                    <label className="text-xs font-semibold text-slate-700">Mật khẩu ban đầu (tối thiểu 8 ký tự) *</label>
                    <button
                      type="button"
                      onClick={() => {
                        setNewPassword(generateStrongPassword());
                        setShowNewPassword(true);
                      }}
                      className="inline-flex items-center gap-1 text-xs font-semibold text-teal-700 hover:underline"
                    >
                      <Sparkles className="h-3.5 w-3.5" />
                      Tạo ngẫu nhiên
                    </button>
                  </div>
                  <div className="relative">
                    <input
                      type={showNewPassword ? 'text' : 'password'}
                      required
                      minLength={8}
                      value={newPassword}
                      onChange={e => setNewPassword(e.target.value)}
                      className="w-full rounded-xl border border-slate-200 py-2 pr-10 pl-3 text-sm font-mono focus:border-teal-600 focus:outline-none"
                    />
                    <button
                      type="button"
                      onClick={() => setShowNewPassword(v => !v)}
                      className="absolute top-1/2 right-3 -translate-y-1/2 text-slate-400 hover:text-slate-600"
                    >
                      {showNewPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                    </button>
                  </div>
                </div>
              </div>

              {newRole === 'admin' && (
                <div className="rounded-xl border border-indigo-200 bg-indigo-50/50 p-3.5 space-y-2">
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-bold text-indigo-900">Phân quyền Quản trị viên *</span>
                    <button
                      type="button"
                      onClick={() => setNewPerms([...ADMIN_PERMISSIONS])}
                      className="text-xs font-semibold text-indigo-700 hover:underline"
                    >
                      Chọn toàn quyền
                    </button>
                  </div>
                  <div className="grid gap-1.5 sm:grid-cols-2">
                    {ADMIN_PERMISSIONS.map(perm => (
                      <label key={perm} className="flex items-center gap-2 text-xs text-slate-700">
                        <input
                          type="checkbox"
                          checked={newPerms.includes(perm)}
                          onChange={e =>
                            setNewPerms(prev =>
                              e.target.checked ? [...prev, perm] : prev.filter(p => p !== perm),
                            )
                          }
                          className="h-4 w-4 rounded accent-teal-700"
                        />
                        <span>{PERMISSION_LABELS[perm] ?? perm}</span>
                      </label>
                    ))}
                  </div>
                </div>
              )}

              {newRole === 'rescue' && (
                <div className="rounded-xl border border-teal-200 bg-teal-50/50 p-3.5 space-y-3">
                  <div className="text-xs font-bold text-teal-900">Thông tin hồ sơ Đội cứu hộ</div>
                  <div className="grid gap-2.5 sm:grid-cols-2">
                    <div>
                      <label className="mb-1 block text-xs font-semibold text-slate-700">Tỉnh/TP phụ trách *</label>
                      <select
                        value={teamProvince}
                        onChange={e => setTeamProvince(e.target.value)}
                        className="w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs"
                      >
                        {vietnamProvinces.map(p => (
                          <option key={p} value={p}>{p}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label className="mb-1 block text-xs font-semibold text-slate-700">Số thành viên</label>
                      <input
                        type="number"
                        min={1}
                        max={500}
                        value={teamMembers}
                        onChange={e => setTeamMembers(e.target.value)}
                        className="w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs"
                      />
                    </div>
                    <div>
                      <label className="mb-1 block text-xs font-semibold text-slate-700">Tên đội (nếu khác tên hiển thị)</label>
                      <input
                        type="text"
                        value={teamName}
                        onChange={e => setTeamName(e.target.value)}
                        className="w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs"
                      />
                    </div>
                    <div>
                      <label className="mb-1 block text-xs font-semibold text-slate-700">Tên đội trưởng</label>
                      <input
                        type="text"
                        value={teamLeader}
                        onChange={e => setTeamLeader(e.target.value)}
                        className="w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs"
                      />
                    </div>
                    <div className="sm:col-span-2">
                      <label className="mb-1 block text-xs font-semibold text-slate-700">Phương tiện / trang thiết bị</label>
                      <input
                        type="text"
                        placeholder="vd: 2 xuồng máy, áo phao, bộ đàm"
                        value={teamVehicles}
                        onChange={e => setTeamVehicles(e.target.value)}
                        className="w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs"
                      />
                    </div>
                  </div>
                  <label className="flex items-center gap-2 text-xs font-semibold text-teal-900">
                    <input
                      type="checkbox"
                      checked={teamApproved}
                      onChange={e => setTeamApproved(e.target.checked)}
                      className="h-4 w-4 rounded accent-teal-700"
                    />
                    Phê duyệt hoạt động ngay (đội đăng nhập xong có thể nhận nhiệm vụ ngay)
                  </label>
                </div>
              )}

              <div>
                <label className="mb-1 block text-xs font-semibold text-slate-700">Ghi chú cấp tài khoản (lưu Audit Log)</label>
                <input
                  type="text"
                  placeholder="vd: Cấp cho ban điều phối tỉnh Thừa Thiên Huế"
                  value={newReason}
                  onChange={e => setNewReason(e.target.value)}
                  className="w-full rounded-xl border border-slate-200 px-3 py-2 text-sm"
                />
              </div>

              <div className="flex justify-end gap-2 pt-2">
                <button type="button" onClick={() => setCreateOpen(false)} className="rounded-xl border border-slate-200 px-4 py-2 text-sm">
                  Hủy
                </button>
                <button
                  type="submit"
                  disabled={creating}
                  className="rounded-xl bg-teal-700 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50"
                >
                  {creating ? 'Đang tạo...' : 'Xác nhận cấp tài khoản'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal thông tin tài khoản vừa tạo */}
      {createdSummary && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl bg-white p-6 shadow-xl">
            <div className="flex items-center gap-2 text-emerald-700">
              <ShieldCheck className="h-6 w-6" />
              <h3 className="text-lg font-bold">Đã cấp tài khoản thành công</h3>
            </div>
            <p className="mt-1 text-xs text-slate-500">
              Sao chép thông tin đăng nhập dưới đây để bàn giao cho người sử dụng (mật khẩu chỉ hiển thị 1 lần).
            </p>
            <div className="mt-4 space-y-1.5 rounded-xl bg-slate-50 p-4 text-sm">
              <div>Tên: <strong>{createdSummary.displayName}</strong></div>
              <div>Vai trò: <strong>{createdSummary.role}</strong></div>
              <div>Tài khoản: <strong className="font-mono">{createdSummary.identifier}</strong></div>
              <div>Mật khẩu: <strong className="font-mono text-teal-800">{createdSummary.password}</strong></div>
            </div>
            <div className="mt-4 flex justify-end gap-2">
              <button
                type="button"
                onClick={async () => {
                  await navigator.clipboard.writeText(
                    `Tài khoản: ${createdSummary.identifier}\nMật khẩu: ${createdSummary.password}`,
                  );
                  setCopied(true);
                  setTimeout(() => setCopied(false), 2000);
                }}
                className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 px-3.5 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
              >
                {copied ? <Check className="h-4 w-4 text-emerald-600" /> : <Copy className="h-4 w-4" />}
                {copied ? 'Đã sao chép' : 'Sao chép thông tin'}
              </button>
              <button
                type="button"
                onClick={() => setCreatedSummary(null)}
                className="rounded-xl bg-teal-700 px-4 py-2 text-xs font-semibold text-white"
              >
                Đóng
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Modal cập nhật quyền Admin */}
      {permTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <div className="w-full max-w-md rounded-2xl bg-white p-6 shadow-xl">
            <h3 className="text-lg font-bold text-slate-900">Phân quyền: {permTarget.displayName}</h3>
            <div className="mt-4 space-y-2">
              {ADMIN_PERMISSIONS.map(perm => (
                <label key={perm} className="flex items-center gap-2.5 text-sm text-slate-700">
                  <input
                    type="checkbox"
                    checked={permSelection.includes(perm)}
                    onChange={e =>
                      setPermSelection(prev =>
                        e.target.checked ? [...prev, perm] : prev.filter(p => p !== perm),
                      )
                    }
                    className="h-4 w-4 rounded accent-teal-700"
                  />
                  <span>{PERMISSION_LABELS[perm] ?? perm}</span>
                </label>
              ))}
            </div>
            <div className="mt-5 flex justify-end gap-2">
              <button type="button" onClick={() => setPermTarget(null)} className="rounded-xl border border-slate-200 px-4 py-2 text-sm">
                Hủy
              </button>
              <button
                type="button"
                disabled={permSaving}
                onClick={handleSavePermissions}
                className="rounded-xl bg-teal-700 px-4 py-2 text-sm font-semibold text-white disabled:opacity-50"
              >
                {permSaving ? 'Đang lưu...' : 'Lưu phân quyền'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Modal Khóa / Mở khóa */}
      {lockTarget && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4">
          <form onSubmit={handleConfirmLock} className="w-full max-w-md rounded-2xl bg-white p-6 shadow-xl">
            <h3 className="text-lg font-bold text-slate-900">
              {lockTarget.locked ? 'Mở khóa tài khoản' : 'Khóa tài khoản'}: {lockTarget.displayName}
            </h3>
            <p className="mt-1 text-xs text-slate-500">
              {lockTarget.locked
                ? 'Cho phép tài khoản này đăng nhập lại.'
                : 'Thu hồi phiên đăng nhập hiện tại và trả các nhiệm vụ đang mở (nếu là đội cứu hộ).'}
            </p>
            <textarea
              rows={2}
              required={!lockTarget.locked}
              minLength={lockTarget.locked ? 0 : 3}
              placeholder="Nhập lý do (tối thiểu 3 ký tự khi khóa)..."
              value={lockReason}
              onChange={e => setLockReason(e.target.value)}
              className="mt-3 w-full rounded-xl border border-slate-200 px-3 py-2 text-sm focus:border-teal-600 focus:outline-none"
            />
            <div className="mt-4 flex justify-end gap-2">
              <button type="button" onClick={() => setLockTarget(null)} className="rounded-xl border border-slate-200 px-4 py-2 text-sm">
                Hủy
              </button>
              <button
                type="submit"
                disabled={lockSaving}
                className={`rounded-xl px-4 py-2 text-sm font-semibold text-white disabled:opacity-50 ${
                  lockTarget.locked ? 'bg-emerald-600' : 'bg-red-600'
                }`}
              >
                {lockSaving ? 'Đang xử lý...' : lockTarget.locked ? 'Mở khóa' : 'Xác nhận khóa'}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
