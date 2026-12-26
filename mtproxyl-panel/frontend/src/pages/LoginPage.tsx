import { useEffect, useRef, useState, FormEvent } from 'react';
import { Eye, EyeOff } from 'lucide-react';
import { Navigate, useLocation } from 'react-router-dom';
import { useAuth } from '@/hooks/useAuth';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { brandingApi } from '@/lib/api';
import { useBranding } from '@/hooks/useBranding';

export function LoginPage() {
  const location = useLocation();
  const { username, login } = useAuth();
  const sending = useRef(false);
  const userInputRef = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (window.matchMedia('(pointer: fine)').matches) userInputRef.current?.focus();
  }, []);
  const [user, setUser] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [password, setPassword] = useState('');
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);
  const { branding } = useBranding();

  const backgroundURL = branding.has_background
    ? brandingApi.backgroundURL(branding.background_revision)
    : '';

  if (username) {
    return <Navigate to={location.state?.changes ? "/changes" : "/"} replace />;
  }

  const handleSubmit = async (e: FormEvent) => {
    e.preventDefault();
    if (sending.current) return;
    sending.current = true;
    setError('');
    setLoading(true);
    try {
      await login(user, password);
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Не удалось войти');
    } finally {
      sending.current = false;
      setLoading(false);
    }
  };

  return (
    <div
      className="min-h-dvh flex items-center justify-center bg-background bg-cover bg-center px-4"
      style={backgroundURL ? {
        backgroundImage: `linear-gradient(rgba(8, 11, 18, 0.68), rgba(8, 11, 18, 0.78)), url("${backgroundURL}")`,
      } : undefined}
    >
      <div className="w-full max-w-sm">
        <div className="text-center mb-8">
          <h1 className={backgroundURL ? 'text-2xl font-bold text-white drop-shadow break-words' : 'text-2xl font-bold text-text-primary break-words'}>
            {branding.login_title}
          </h1>
          {branding.login_subtitle && (
            <p className={backgroundURL ? 'text-sm text-white/80 mt-1 drop-shadow' : 'text-sm text-text-secondary mt-1'}>
              {branding.login_subtitle}
            </p>
          )}
        </div>

        <form
          onSubmit={handleSubmit}
          className="bg-surface/95 backdrop-blur-sm border border-border rounded-xl p-5 sm:p-6 space-y-5 shadow-lg"
        >
          <div className="space-y-2">
            <Label htmlFor="username">Имя пользователя</Label>
            <Input
              ref={userInputRef}
              id="username"
              name="username"
              autoComplete="username"
              autoCapitalize="none"
              autoCorrect="off"
              spellCheck={false}
              value={user}
              onChange={(e) => setUser(e.target.value)}
              placeholder="admin"
              required
            />
          </div>

          <div className="space-y-2">
            <Label htmlFor="password">Пароль</Label>
            <div className="relative">
              <Input
                id="password"
                name="password"
                autoComplete="current-password"
                type={showPassword ? 'text' : 'password'}
                className="pr-12"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••"
                required
              />
              <button
                type="button"
                className="absolute inset-y-0 right-0 grid w-11 place-items-center rounded-lg text-text-muted hover:text-text"
                aria-label={showPassword ? 'Скрыть пароль' : 'Показать пароль'}
                onClick={() => setShowPassword(shown => !shown)}
              >
                {showPassword ? <EyeOff size={18} aria-hidden="true" /> : <Eye size={18} aria-hidden="true" />}
              </button>
            </div>
          </div>

          {error && (
            <p role="alert" className="text-sm text-danger">{error}</p>
          )}

          <Button type="submit" className="w-full" disabled={loading}>
            {loading ? 'Вход…' : 'Войти'}
          </Button>
        </form>
      </div>
    </div>
  );
}
