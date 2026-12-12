import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from 'react';
import { adminApi, ApiClientError, getStoredToken, onUnauthorized, setStoredToken } from '../lib/api';
import type { Actor } from '../types/api';

interface AuthContextValue {
  actor: Actor | null;
  loading: boolean;
  login: (identifier: string, password: string) => Promise<void>;
  logout: () => Promise<void>;
  hasPermission: (perm: string) => boolean;
}

const AuthContext = createContext<AuthContextValue | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [actor, setActor] = useState<Actor | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    onUnauthorized(() => setActor(null));

    const token = getStoredToken();
    if (!token) {
      setLoading(false);
      return;
    }

    adminApi
      .me()
      .then(user => {
        if (user.role !== 'admin') {
          setStoredToken(null);
          setActor(null);
        } else {
          setActor(user);
        }
      })
      .catch(() => {
        setStoredToken(null);
        setActor(null);
      })
      .finally(() => setLoading(false));
  }, []);

  const login = useCallback(async (identifier: string, password: string) => {
    const res = await adminApi.login(identifier.trim(), password);
    if (res.account.role !== 'admin') {
      try {
        await adminApi.logout(res.token);
      } catch {
        // Ignore cleanup failure when rejecting non-admin session
      }
      throw new ApiClientError(
        403,
        'ROLE_MISMATCH',
        'Cổng web này chỉ dành cho tài khoản Quản trị viên.',
      );
    }
    setStoredToken(res.token);
    setActor(res.account);
  }, []);

  const logout = useCallback(async () => {
    try {
      await adminApi.logout();
    } catch {
      // Ignore network failure on local sign out
    } finally {
      setStoredToken(null);
      setActor(null);
    }
  }, []);

  const hasPermission = useCallback(
    (perm: string) => Boolean(actor?.permissions?.includes(perm)),
    [actor],
  );

  return (
    <AuthContext.Provider value={{ actor, loading, login, logout, hasPermission }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
}
