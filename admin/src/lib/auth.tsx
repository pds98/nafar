"use client";

import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from "react";
import { api, clearToken, getToken, setToken, type Me, type OtpVerifyIn } from "./api";

interface AuthState {
  me: Me | null;
  loading: boolean;
  login: (identifier: string, password: string) => Promise<void>;
  /** Phone + SMS code sign-in. Rethrows `ApiError` (e.g. `full_name_required`). */
  loginWithOtp: (body: OtpVerifyIn) => Promise<void>;
  logout: () => void;
}

const AuthContext = createContext<AuthState | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [me, setMe] = useState<Me | null>(null);
  const [loading, setLoading] = useState(true);

  const refresh = useCallback(async () => {
    if (!getToken()) {
      setMe(null);
      setLoading(false);
      return;
    }
    try {
      setMe(await api.me());
    } catch {
      setMe(null);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const login = useCallback(
    async (identifier: string, password: string) => {
      const tok = await api.login(identifier, password);
      setToken(tok.access_token);
      setLoading(true);
      await refresh();
    },
    [refresh],
  );

  const loginWithOtp = useCallback(
    async (body: OtpVerifyIn) => {
      const tok = await api.verifyOtp(body);
      setToken(tok.access_token);
      setLoading(true);
      await refresh();
    },
    [refresh],
  );

  const logout = useCallback(() => {
    clearToken();
    setMe(null);
  }, []);

  return <AuthContext.Provider value={{ me, loading, login, loginWithOtp, logout }}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error("useAuth must be used inside <AuthProvider>");
  return ctx;
}
