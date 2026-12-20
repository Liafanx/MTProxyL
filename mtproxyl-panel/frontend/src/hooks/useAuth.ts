import { createContext, useContext, useState, useRef, useEffect, useCallback } from 'react';
import { authApi, sessionExpiredEvent } from '@/lib/api';

interface AuthState {
  username: string | null;
  loading: boolean;
  login: (username: string, password: string) => Promise<void>;
  logout: () => Promise<void>;
}

export const AuthContext = createContext<AuthState>({
  username: null,
  loading: true,
  login: async () => {},
  logout: async () => {},
});

export function useAuth() {
  return useContext(AuthContext);
}

export function useAuthProvider(): AuthState {
  const [username, setUsername] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);

  const generation = useRef(0);

  useEffect(() => {
    const id = ++generation.current;
    const expire = () => {
      generation.current++;
      setUsername(null);
      setLoading(false);
    };
    window.addEventListener(sessionExpiredEvent, expire);
    authApi.me()
      .then(data => { if (id === generation.current) setUsername(data.username); })
      .catch(() => { if (id === generation.current) setUsername(null); })
      .finally(() => { if (id === generation.current) setLoading(false); });
    return () => {
      generation.current++;
      window.removeEventListener(sessionExpiredEvent, expire);
    };
  }, []);

  const login = useCallback(async (user: string, password: string) => {
    const id = ++generation.current;
    try {
      const data = await authApi.login(user, password);
      if (id === generation.current) setUsername(data.username);
    } finally {
      if (id === generation.current) setLoading(false);
    }
  }, []);

  const logout = useCallback(async () => {
    generation.current++;
    await authApi.logout();
    setUsername(null);
  }, []);

  return { username, loading, login, logout };
}
