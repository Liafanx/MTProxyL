package server

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/acme/autocert"

	"github.com/Liafanx/mtproxyl-panel/internal/auth"
	"github.com/Liafanx/mtproxyl-panel/internal/auto_update"
	"github.com/Liafanx/mtproxyl-panel/internal/config"
	"github.com/Liafanx/mtproxyl-panel/internal/github"
	"github.com/Liafanx/mtproxyl-panel/internal/history"
	"github.com/Liafanx/mtproxyl-panel/internal/logs"
	"github.com/Liafanx/mtproxyl-panel/internal/mtddshim"
	"github.com/Liafanx/mtproxyl-panel/internal/mtproxylctl"
	"github.com/Liafanx/mtproxyl-panel/internal/panel_updater"
	"github.com/Liafanx/mtproxyl-panel/internal/proxy"
	"github.com/Liafanx/mtproxyl-panel/internal/spa"
	"github.com/Liafanx/mtproxyl-panel/internal/telemt_config"
	"github.com/Liafanx/mtproxyl-panel/internal/updater"
	"github.com/Liafanx/mtproxyl-panel/internal/ws"
)

// loginRateLimiter tracks failed login attempts per IP.
type loginRateLimiter struct {
	mu       sync.Mutex
	attempts map[string][]time.Time
}

func newLoginRateLimiter() *loginRateLimiter {
	rl := &loginRateLimiter{attempts: make(map[string][]time.Time)}
	go rl.cleanup()
	return rl
}

// cleanup periodically removes stale entries to prevent unbounded memory growth.
func (rl *loginRateLimiter) cleanup() {
	ticker := time.NewTicker(10 * time.Minute)
	defer ticker.Stop()
	for range ticker.C {
		rl.mu.Lock()
		now := time.Now()
		for ip, times := range rl.attempts {
			valid := times[:0]
			for _, t := range times {
				if now.Sub(t) < 5*time.Minute {
					valid = append(valid, t)
				}
			}
			if len(valid) == 0 {
				delete(rl.attempts, ip)
			} else {
				rl.attempts[ip] = valid
			}
		}
		rl.mu.Unlock()
	}
}

// take atomically reserves one password check. Recording only after bcrypt
// allowed many parallel requests from the same address to pass the check and
// consume all CPU before the first failure was stored.
func (rl *loginRateLimiter) take(ip string, maxAttempts int, window time.Duration) bool {
	rl.mu.Lock()
	defer rl.mu.Unlock()

	now := time.Now()
	cutoff := now.Add(-window)

	// Remove expired entries
	valid := rl.attempts[ip][:0]
	for _, t := range rl.attempts[ip] {
		if t.After(cutoff) {
			valid = append(valid, t)
		}
	}
	rl.attempts[ip] = valid
	if len(valid) >= maxAttempts {
		return false
	}
	rl.attempts[ip] = append(valid, now)
	return true
}

// reset forgets successful attempts. Legitimate logins do not spend the
// failure budget, while concurrent guesses are still bounded before bcrypt.
func (rl *loginRateLimiter) reset(ip string) {
	rl.mu.Lock()
	defer rl.mu.Unlock()
	delete(rl.attempts, ip)
}

// loginClientIP trusts a forwarded address only from a local reverse proxy.
// The rightmost valid item is the peer connected to that proxy; this remains
// safe with legacy `$proxy_add_x_forwarded_for`, where a client could prepend
// arbitrary values to the header.
func loginClientIP(r *http.Request) string {
	host := r.RemoteAddr
	if parsedHost, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		host = parsedHost
	}
	host = strings.Trim(host, "[]")
	peer := net.ParseIP(host)
	if peer == nil || !peer.IsLoopback() {
		return host
	}

	parts := strings.Split(r.Header.Get("X-Forwarded-For"), ",")
	for i := len(parts) - 1; i >= 0; i-- {
		candidate := strings.Trim(strings.TrimSpace(parts[i]), "[]")
		if net.ParseIP(candidate) != nil {
			return candidate
		}
	}
	return host
}

type Server struct {
	cfg    *config.Config
	client *mtproxylctl.Client
	shim   *mtddshim.Shim
}

func New(cfg *config.Config) *Server {
	if cfg == nil {
		cfg = &config.Config{}
	}
	s := &Server{cfg: cfg, client: mtproxylctl.New(cfg.Mtproxyl)}
	if s.client.Enabled() {
		s.shim = mtddshim.New(s.client)
	}
	return s
}

type jsonResponse struct {
	OK   bool        `json:"ok"`
	Data interface{} `json:"data,omitempty"`
}

type loginRequest struct {
	Username string `json:"username"`
	Password string `json:"password"`
}

func writeJSON(w http.ResponseWriter, status int, v interface{}) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(v); err != nil {
		log.Printf("json encode error: %v", err)
	}
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(map[string]interface{}{
		"ok": false,
		"error": map[string]string{
			"code":    code,
			"message": message,
		},
	})
}

func (s *Server) Run(version string, distFS fs.FS) error {
	jwtSecret := []byte(s.cfg.Auth.JWTSecret)

	ttl, err := time.ParseDuration(s.cfg.Auth.SessionTTL)
	if err != nil {
		ttl = 24 * time.Hour
	}

	telemtProxy, err := proxy.NewTelemtProxy(s.cfg.Telemt.URL, s.cfg.Telemt.AuthHeader)
	if err != nil {
		return err
	}
	// Цель mtdd говорит не на API telemt: страницы, WS и история получают
	// ответы telemt из снимка MTProxyL. Без моста к MTProxyL цели mtdd нет.
	if s.shim != nil {
		telemtProxy.WrapTransport(s.shim.Wrap)
	}

	limiter := newLoginRateLimiter()
	mux := http.NewServeMux()
	branding, err := newBrandingStore(s.cfg.DataDir)
	if err != nil {
		return fmt.Errorf("panel branding: %w", err)
	}
	s.registerBrandingRoutes(mux, jwtSecret, branding)
	theme, err := newThemeStore(s.cfg.DataDir)
	if err != nil {
		return fmt.Errorf("panel theme: %w", err)
	}
	s.registerThemeRoutes(mux, jwtSecret, theme)
	s.registerAppearanceRoutes(mux, jwtSecret, branding, theme)

	// Auth endpoints
	mux.HandleFunc("POST /api/auth/login", func(w http.ResponseWriter, r *http.Request) {
		started := time.Now()
		ip := loginClientIP(r)

		r.Body = http.MaxBytesReader(w, r.Body, 1<<20) // 1 MB limit
		var req loginRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Некорректное тело запроса")
			return
		}
		if !limiter.take(ip, 5, time.Minute) {
			writeError(w, http.StatusTooManyRequests, "rate_limited", "Слишком много попыток входа, повторите позже")
			return
		}
		log.Printf("[auth] login started from %s", ip)

		// Всегда считаем bcrypt до проверки логина, чтобы не выдавать timing-оракул.
		passOK := auth.CheckPassword(req.Password, s.cfg.Auth.PasswordHash)
		userOK := subtle.ConstantTimeCompare([]byte(req.Username), []byte(s.cfg.Auth.Username)) == 1
		if !passOK || !userOK {
			log.Printf("[auth] login failed from %s (%s)", ip, time.Since(started).Round(time.Millisecond))
			writeError(w, http.StatusUnauthorized, "unauthorized", "Неверный логин или пароль")
			return
		}
		limiter.reset(ip)

		token, err := auth.GenerateToken(req.Username, jwtSecret, ttl)
		if err != nil {
			log.Printf("[auth] login token error from %s: %v", ip, err)
			writeError(w, http.StatusInternalServerError, "internal_error", "Не удалось создать токен сессии")
			return
		}

		cookiePath := "/"
		if s.cfg.BasePath != "" {
			cookiePath = s.cfg.BasePath + "/"
		}
		http.SetCookie(w, &http.Cookie{
			Name:     "session",
			Value:    token,
			Path:     cookiePath,
			MaxAge:   int(ttl.Seconds()),
			HttpOnly: true,
			SameSite: http.SameSiteStrictMode,
			Secure:   requestIsHTTPS(r),
		})

		writeJSON(w, http.StatusOK, jsonResponse{
			OK:   true,
			Data: map[string]string{"username": req.Username},
		})
		log.Printf("[auth] login succeeded from %s (%s)", ip, time.Since(started).Round(time.Millisecond))
	})

	mux.HandleFunc("POST /api/auth/logout", func(w http.ResponseWriter, r *http.Request) {
		cookiePath := "/"
		if s.cfg.BasePath != "" {
			cookiePath = s.cfg.BasePath + "/"
		}
		http.SetCookie(w, &http.Cookie{
			Name:     "session",
			Value:    "",
			Path:     cookiePath,
			MaxAge:   -1,
			HttpOnly: true,
			SameSite: http.SameSiteStrictMode,
			Secure:   requestIsHTTPS(r),
		})
		writeJSON(w, http.StatusOK, jsonResponse{OK: true})
	})

	mux.Handle("GET /api/auth/me", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, jsonResponse{
			OK:   true,
			Data: map[string]string{"username": r.Header.Get("X-Auth-User")},
		})
	})))

	// User defaults endpoint
	mux.Handle("GET /api/users/defaults", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: s.cfg.Users})
	})))

	// WebSocket endpoint (auth checked via cookie on upgrade)
	wsHandler := ws.NewHandler(s.cfg.Telemt.URL, s.cfg.Telemt.AuthHeader)
	if s.shim != nil {
		wsHandler.WrapTransport(s.shim.Wrap)
	}
	mux.Handle("/api/ws", auth.RequireAuth(jwtSecret, wsHandler))

	// История метрик в памяти: спарклайны и график нагрузки на дашборде
	var recorder *history.Recorder
	if s.cfg.History.IsEnabled() {
		recorder = history.NewRecorder(telemtProxy)
		if s.cfg.DataDir != "" {
			traffic := history.NewTrafficStore(filepath.Join(s.cfg.DataDir, "traffic-history.json"))
			if err := traffic.Load(); err != nil {
				log.Printf("history: история трафика не загружена: %v", err)
			}
			recorder.WithTrafficStore(traffic)
			fingerprints := history.NewFingerprintStore(filepath.Join(s.cfg.DataDir, "tls-fingerprints.json"))
			if err := fingerprints.Load(); err != nil {
				log.Printf("history: история отпечатков не загружена: %v", err)
			}
			recorder.WithFingerprintStore(fingerprints)
			limitsPath := filepath.Join(s.cfg.DataDir, "history-limits.json")
			limits, err := history.LoadLimits(limitsPath)
			if err != nil {
				log.Printf("history: пределы хранения не загружены, взяты значения по умолчанию: %v", err)
			}
			recorder.WithLimits(limitsPath, limits)
		}
		historyCtx, stopHistory := context.WithCancel(context.Background())
		defer stopHistory()
		go recorder.Run(historyCtx)
	}
	s.registerHistoryRoutes(mux, jwtSecret, recorder)
	s.registerFingerprintRoutes(mux, jwtSecret, recorder, telemtProxy)

	// Update endpoints
	upd := updater.New(
		s.cfg.Telemt.URL,
		s.cfg.Telemt.BinaryPath,
		s.cfg.Telemt.ServiceName,
		s.cfg.Telemt.GithubRepo,
		s.cfg.Telemt.AuthHeader,
		s.cfg.DataDir,
		s.cfg.Panel.MaxNewerReleases,
		s.cfg.Panel.MaxOlderReleases,
		s.cfg.Panel.GithubToken,
	)

	mux.Handle("GET /api/update/check", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		result, err := upd.Check()
		if err != nil {
			writeError(w, http.StatusBadGateway, "update_check_failed", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: result})
	})))

	mux.Handle("GET /api/update/releases", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		result, err := upd.Releases()
		if err != nil {
			writeError(w, http.StatusInternalServerError, "RELEASES_ERROR", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: result})
	})))

	mux.Handle("POST /api/update/apply", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			Version string `json:"version"`
		}
		// Body is optional — ignore decode errors for backward compat
		_ = json.NewDecoder(r.Body).Decode(&req)

		if req.Version != "" {
			if err := github.ValidateTag(req.Version); err != nil {
				writeError(w, http.StatusBadRequest, "INVALID_TAG", err.Error())
				return
			}
		}
		if err := upd.Apply(req.Version); err != nil {
			writeError(w, http.StatusConflict, "UPDATE_IN_PROGRESS", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: upd.GetStatus()})
	})))

	mux.Handle("GET /api/update/status", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: upd.GetStatus()})
	})))

	// Panel update endpoints
	panelUpd := panel_updater.New(
		version,
		s.cfg.Panel.BinaryPath,
		s.cfg.Panel.ServiceName,
		s.cfg.Panel.GithubRepo,
		s.cfg.DataDir,
		s.cfg.Panel.MaxNewerReleases,
		s.cfg.Panel.MaxOlderReleases,
		s.cfg.Panel.GithubToken,
	)
	// Через него апдейтер перевыпустит права sudo сразу после обновления.
	if s.cfg.Mtproxyl.Enabled {
		panel_updater.SetMtproxylScript(s.cfg.Mtproxyl.ScriptPath)
	}

	mux.Handle("GET /api/panel/update/check", auth.RequireAuth(jwtSecret, panelVersionCheck(panelUpd.Check)))

	mux.Handle("GET /api/panel/update/releases", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		result, err := panelUpd.Releases()
		if err != nil {
			writeError(w, http.StatusInternalServerError, "RELEASES_ERROR", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: result})
	})))

	mux.Handle("POST /api/panel/update/apply", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			Version string `json:"version"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)

		if req.Version != "" {
			if err := github.ValidateTag(req.Version); err != nil {
				writeError(w, http.StatusBadRequest, "INVALID_TAG", err.Error())
				return
			}
		}
		if err := panelUpd.Apply(req.Version); err != nil {
			writeError(w, http.StatusConflict, "UPDATE_IN_PROGRESS", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: panelUpd.GetStatus()})
	})))

	mux.Handle("GET /api/panel/update/status", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: panelUpd.GetStatus()})
	})))

	// Auto-update manager
	autoMgr := auto_update.New()
	autoMgr.Register("panel", auto_update.Component{
		CheckFn: func() (*auto_update.CheckResult, error) {
			r, err := panelUpd.Check()
			if err != nil {
				return nil, err
			}
			return &auto_update.CheckResult{
				CurrentVersion:  r.CurrentVersion,
				LatestVersion:   r.LatestVersion,
				UpdateAvailable: r.UpdateAvailable,
				ReleaseName:     r.ReleaseName,
				ReleaseURL:      r.ReleaseURL,
				PublishedAt:     r.PublishedAt,
				Changelog:       r.Changelog,
			}, nil
		},
		ApplyFn: func(version string) error { return panelUpd.Apply(version) },
	}, auto_update.ComponentConfig{
		Enabled:       s.cfg.Panel.AutoUpdate.Enabled,
		CheckInterval: s.cfg.Panel.AutoUpdate.CheckInterval,
		AutoApply:     s.cfg.Panel.AutoUpdate.AutoApply,
	})
	autoMgr.Register("telemt", auto_update.Component{
		CheckFn: func() (*auto_update.CheckResult, error) {
			r, err := upd.Check()
			if err != nil {
				return nil, err
			}
			return &auto_update.CheckResult{
				CurrentVersion:  r.CurrentVersion,
				LatestVersion:   r.LatestVersion,
				UpdateAvailable: r.UpdateAvailable,
				ReleaseName:     r.ReleaseName,
				ReleaseURL:      r.ReleaseURL,
				PublishedAt:     r.PublishedAt,
				Changelog:       r.Changelog,
			}, nil
		},
		ApplyFn: func(version string) error { return upd.Apply(version) },
	}, auto_update.ComponentConfig{
		Enabled:       s.cfg.Telemt.AutoUpdate.Enabled,
		CheckInterval: s.cfg.Telemt.AutoUpdate.CheckInterval,
		AutoApply:     s.cfg.Telemt.AutoUpdate.AutoApply,
	})
	defer autoMgr.StopAll()

	// Auto-update API
	mux.Handle("GET /api/auto-update/status", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: autoMgr.GetStatus()})
	})))
	mux.Handle("PUT /api/auto-update/config", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req auto_update.UpdateConfigRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Некорректное тело запроса")
			return
		}
		autoMgr.UpdateConfig("panel", req.Panel)
		autoMgr.UpdateConfig("telemt", req.Telemt)

		// Persist auto-update settings to config file
		if s.cfg.Path != "" {
			updates := map[string]interface{}{
				"panel.auto_update.enabled":         req.Panel.Enabled,
				"panel.auto_update.check_interval":  req.Panel.CheckInterval,
				"panel.auto_update.auto_apply":      req.Panel.AutoApply,
				"telemt.auto_update.enabled":        req.Telemt.Enabled,
				"telemt.auto_update.check_interval": req.Telemt.CheckInterval,
				"telemt.auto_update.auto_apply":     req.Telemt.AutoApply,
			}
			if _, err := telemt_config.QuickUpdate(s.cfg.Path, updates); err != nil {
				log.Printf("WARNING: failed to persist auto-update config: %s", err)
			}
		}

		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: autoMgr.GetStatus()})
	})))

	// MTProxyL host-level endpoints (mode, selfmask, backups)
	s.registerMtproxylRoutes(mux, jwtSecret)

	// Доступность прокси из России глазами обычных пользователей
	s.registerAvailabilityRoutes(mux, jwtSecret, s.client)

	// Telemt service restart endpoint
	mux.Handle("POST /api/telemt/restart", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if err := updater.RestartService(s.cfg.Telemt.ServiceName); err != nil {
			writeError(w, http.StatusInternalServerError, "restart_failed", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"status": "restarting"}})
	})))

	s.registerConfigRoutes(mux, jwtSecret, telemtProxy)

	// GeoIP lookup endpoint. The database is resolved lazily, so one installed
	// later is picked up on the next lookup without a restart.
	if s.cfg.GeoIP.DBPath == "" {
		// Молчание здесь читалось как «всё в порядке», а в интерфейсе при этом
		// появлялось предупреждение о недоступном GeoIP.
		log.Printf("GeoIP: база не найдена — адреса будут показаны без страны и провайдера; " +
			"установите её из панели (Дополнения) или положите GeoLite2-City.mmdb в data_dir")
	}

	mux.Handle("POST /api/geoip/lookup", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		lookup := getGeoIPLookup(s.cfg)
		if lookup == nil {
			writeError(w, http.StatusServiceUnavailable, "geoip_disabled", "GeoIP database is not configured")
			return
		}

		r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
		var req struct {
			IPs []string `json:"ips"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Некорректное тело запроса")
			return
		}

		if len(req.IPs) > 2000 {
			writeError(w, http.StatusBadRequest, "too_many_ips", "maximum 2000 IPs per request")
			return
		}

		results := lookup.LookupIPs(req.IPs)
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: results})
	})))

	// Logs
	// Источник определяется на каждое подключение: какой движок логировать,
	// зависит от текущего режима, а он меняется на ходу.
	logTarget := func() (service, container string) {
		service, container = s.cfg.Telemt.ServiceName, s.cfg.Telemt.ContainerName
		if !s.client.Enabled() {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		st, err := s.client.GetMode(ctx)
		if err != nil || st == nil || st.LogTarget == "" {
			return
		}
		switch st.LogKind {
		case "docker":
			return "", st.LogTarget
		case "service":
			return st.LogTarget, ""
		}
		return
	}

	mux.Handle("GET /api/logs/status", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		service, container := logTarget()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: logs.CheckStatus(service, container)})
	})))

	logsWsHandler := logs.NewDynamicWsHandler(func() (logs.LogSource, error) {
		service, container := logTarget()
		return logs.DetectSource(service, container)
	}, 2)
	mux.Handle("/api/ws/logs", auth.RequireAuth(jwtSecret, logsWsHandler))

	// Telemt connectivity check (diagnostic endpoint)
	mux.Handle("GET /api/telemt/connectivity", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if s.shim != nil && s.shim.Active(r.Context()) {
			// К mtdd панель ходит не по URL telemt, а через MTProxyL.
			writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]any{
				"status": "ok", "engine_kind": "mtdd", "telemt_url": "mtdd через MTProxyL (target-api snapshot)",
			}})
			return
		}
		result := telemtProxy.ConnectivityCheck()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: result})
	})))

	// Telemt API proxy (kept for direct REST calls like user CRUD)
	mux.Handle("/api/telemt/", auth.RequireAuth(jwtSecret, telemtProxy))

	// SPA
	mux.Handle("/", spa.NewHandler(distFS, s.cfg.BasePath))

	// Build handler chain: securityHeaders → basePathHandler → expectedUser → defaultBodyLimit → mux
	var handler http.Handler = defaultBodyLimit(mux)
	handler = auth.WithExpectedUser(s.cfg.Auth.Username, handler)
	if s.cfg.BasePath != "" {
		handler = basePathHandler(s.cfg.BasePath, handler)
	}
	handler = securityHeaders(handler)

	srv := &http.Server{
		Addr:              s.cfg.Listen,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		// Долгие операции CLI (смена движка, vless on, обновление ядра)
		// укладываются в таймаут команды 10 минут; прежние 60 секунд
		// обрывали соединение, и браузер показывал «Failed to fetch».
		WriteTimeout: 12 * time.Minute,
		IdleTimeout:  120 * time.Second,
	}

	// TLS: ACME (Let's Encrypt)
	if s.cfg.TLS.AcmeDomain != "" {
		manager := &autocert.Manager{
			Cache:      autocert.DirCache(s.cfg.TLS.AcmeCacheDir),
			Prompt:     autocert.AcceptTOS,
			HostPolicy: autocert.HostWhitelist(s.cfg.TLS.AcmeDomain),
		}
		srv.TLSConfig = manager.TLSConfig()

		// HTTP->HTTPS redirect on port 80
		go func() {
			log.Printf("MTProxyL-Panel HTTP->HTTPS redirect on :80")
			if err := http.ListenAndServe(":80", manager.HTTPHandler(nil)); err != nil {
				log.Printf("HTTP redirect server error: %s", err)
			}
		}()

		log.Printf("MTProxyL-Panel listening on %s (ACME TLS, domain: %s)", s.cfg.Listen, s.cfg.TLS.AcmeDomain)
		return srv.ListenAndServeTLS("", "")
	}

	// TLS: self-signed, generated on first start when the files are absent.
	// Checked before the custom-certificate branch because it uses the same
	// cert_file/key_file pair — it only fills them in.
	if s.cfg.TLS.SelfSigned && s.cfg.TLS.CertFile != "" {
		if err := ensureSelfSignedCert(
			s.cfg.TLS.CertFile, s.cfg.TLS.KeyFile, s.cfg.TLS.SelfSignedHosts,
		); err != nil {
			return fmt.Errorf("self-signed TLS: %w", err)
		}
		log.Printf("MTProxyL-Panel listening on %s (TLS, самоподписанный сертификат)", s.cfg.Listen)
		log.Printf("Браузер предупредит о недоверенном сертификате — это ожидаемо")
		return srv.ListenAndServeTLS(s.cfg.TLS.CertFile, s.cfg.TLS.KeyFile)
	}

	// TLS: custom certificates
	if s.cfg.TLS.CertFile != "" {
		log.Printf("MTProxyL-Panel listening on %s (TLS)", s.cfg.Listen)
		return srv.ListenAndServeTLS(s.cfg.TLS.CertFile, s.cfg.TLS.KeyFile)
	}

	// Plain HTTP: пароль администратора и токен сессии уходят открытым
	// текстом, поэтому это стоит сказать вслух, а не молча слушать :8080.
	log.Printf("MTProxyL-Panel listening on %s (HTTP, без шифрования)", s.cfg.Listen)
	log.Printf("ВНИМАНИЕ: пароль и токен сессии передаются открытым текстом. " +
		"Включить HTTPS: self_signed = true в секции [tls] конфига панели")
	return srv.ListenAndServe()
}

func (s *Server) registerConfigRoutes(mux *http.ServeMux, jwtSecret []byte, telemtProxy *proxy.TelemtProxy) {
	mtproxylForConfig := s.client
	// Для файла проверка версии и сама запись должны быть одной операцией.
	editor := make(chan struct{}, 1)
	conflict := func(w http.ResponseWriter) {
		writeError(w, http.StatusConflict, "revision_conflict", "Конфиг изменился на сервере")
	}

	// Helper: resolve Telemt config path from panel config or Telemt API
	getTelemtConfigPath := func(w http.ResponseWriter) (string, bool) {
		if s.cfg.Telemt.ConfigPath != "" {
			return s.cfg.Telemt.ConfigPath, true
		}
		systemInfo, err := telemtProxy.GetSystemInfo()
		if err != nil {
			writeError(w, http.StatusBadGateway, "telemt_api_error", err.Error())
			return "", false
		}
		return systemInfo.ConfigPath, true
	}

	// Telemt config endpoints
	mux.Handle("GET /api/telemt/config/raw", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case editor <- struct{}{}:
			defer func() { <-editor }()
		case <-r.Context().Done():
			return
		}
		target, err := resolveConfigEditTarget(r.Context(), s.cfg.Telemt, mtproxylForConfig)
		if err != nil {
			writeCLIError(w, "config_target_failed", err)
			return
		}

		if target.Mode == "api" {
			sections, revision, err := telemtProxy.GetManagedConfig()
			if err != nil {
				writeError(w, http.StatusBadGateway, "telemt_api_error", err.Error())
				return
			}
			content, err := telemt_config.SectionsToTOML(sections)
			if err != nil {
				writeError(w, http.StatusInternalServerError, "render_failed", err.Error())
				return
			}
			writeJSON(w, http.StatusOK, jsonResponse{
				OK: true,
				Data: map[string]string{
					"content": content,
					"path":    "telemt://v1/config",
					"hash":    revision,
					"mode":    "api",
				},
			})
			return
		}

		// file mode
		configPath := target.Path
		if configPath == "" {
			var ok bool
			if configPath, ok = getTelemtConfigPath(w); !ok {
				return
			}
		}
		var content, hash string
		if target.Reanimator {
			raw, err := mtproxylForConfig.TargetConfigShow(r.Context())
			if err != nil {
				writeCLIError(w, "read_config_failed", err)
				return
			}
			content, hash = raw, telemt_config.Hash(raw)
		} else {
			var err error
			if content, hash, err = telemt_config.ReadConfig(configPath); err != nil {
				writeError(w, http.StatusInternalServerError, "read_config_failed", err.Error())
				return
			}
		}
		data := map[string]string{
			"content": content,
			"path":    configPath,
			"hash":    hash,
			"mode":    "file",
		}
		if target.Reanimator {
			// Панель показывает это как причину, почему баннер про заводские
			// значения не появился и правится именно файл.
			data["mode_reason"] = "reanimator"
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: data})
	})))

	mux.Handle("POST /api/telemt/config/save", auth.RequireAuth(jwtSecret, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			Content string `json:"content"`
			Hash    string `json:"hash"`
			Restart bool   `json:"restart"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Некорректное тело запроса")
			return
		}

		select {
		case editor <- struct{}{}:
			defer func() { <-editor }()
		case <-r.Context().Done():
			return
		}
		target, err := resolveConfigEditTarget(r.Context(), s.cfg.Telemt, mtproxylForConfig)
		if err != nil {
			writeCLIError(w, "config_target_failed", err)
			return
		}

		if target.Mode == "api" {
			sections, err := telemt_config.TOMLToSections(req.Content)
			if err != nil {
				writeError(w, http.StatusBadRequest, "invalid_toml", err.Error())
				return
			}
			// Только изменённые секции: редактор заполняется действующей
			// конфигурацией движка, и отправка целиком записала бы заводские
			// значения в файл явно.
			current, revision, err := telemtProxy.GetManagedConfig()
			if err != nil {
				writeError(w, http.StatusBadGateway, "telemt_api_error", err.Error())
				return
			}
			if req.Hash != "" && revision != "" && revision != req.Hash {
				conflict(w)
				return
			}
			sections = telemt_config.ChangedSections(sections, current)
			if len(sections) == 0 {
				writeJSON(w, http.StatusOK, jsonResponse{
					OK: true,
					Data: map[string]interface{}{
						"success": true, "new_hash": req.Hash, "changed": false,
					},
				})
				return
			}
			res, err := telemtProxy.PatchManagedConfig(sections, req.Hash)
			if err != nil {
				var apiErr *proxy.TelemtAPIError
				if errors.As(err, &apiErr) {
					writeError(w, apiErr.Status, apiErr.Code, apiErr.Message)
					return
				}
				writeError(w, http.StatusBadGateway, "telemt_api_error", err.Error())
				return
			}
			if req.Restart || res.RestartRequired {
				if err := updater.RestartService(s.cfg.Telemt.ServiceName); err != nil {
					writeError(w, http.StatusInternalServerError, "restart_failed", err.Error())
					return
				}
			}
			writeJSON(w, http.StatusOK, jsonResponse{
				OK: true,
				Data: map[string]interface{}{
					"success":          true,
					"new_hash":         res.Revision,
					"restart_required": res.RestartRequired,
					"changed":          res.Changed,
				},
			})
			return
		}

		// file mode
		if target.Reanimator {
			// Перезапуск тоже за MTProxyL: цель может быть контейнером или
			// юнитом, а панель настроена на имя службы своего движка.
			if req.Hash != "" {
				raw, err := mtproxylForConfig.TargetConfigShow(r.Context())
				if err != nil {
					writeCLIError(w, "read_config_failed", err)
					return
				}
				if req.Hash != telemt_config.Hash(raw) {
					conflict(w)
					return
				}
			}
			if _, err := mtproxylForConfig.TargetConfigWrite(r.Context(), req.Content, req.Restart); err != nil {
				writeCLIError(w, "save_failed", err)
				return
			}
			writeJSON(w, http.StatusOK, jsonResponse{
				OK:   true,
				Data: map[string]interface{}{"success": true, "new_hash": telemt_config.Hash(strings.TrimRight(req.Content, "\n") + "\n")},
			})
			return
		}

		configPath := target.Path
		if configPath == "" {
			var ok bool
			if configPath, ok = getTelemtConfigPath(w); !ok {
				return
			}
		}
		backupDir := filepath.Join(os.TempDir(), "mtproxyl-panel-config-backups")
		if s.cfg.DataDir != "" {
			backupDir = filepath.Join(s.cfg.DataDir, "config-backups")
		}
		newHash, err := telemt_config.SaveConfigRevision(configPath, req.Content, backupDir, req.Hash)
		if errors.Is(err, telemt_config.ErrRevisionConflict) {
			conflict(w)
			return
		}
		if err != nil {
			writeError(w, http.StatusBadRequest, "save_failed", err.Error())
			return
		}
		if req.Restart {
			if err := updater.RestartService(s.cfg.Telemt.ServiceName); err != nil {
				writeError(w, http.StatusInternalServerError, "restart_failed", err.Error())
				return
			}
		}
		writeJSON(w, http.StatusOK, jsonResponse{
			OK:   true,
			Data: map[string]interface{}{"success": true, "new_hash": newHash},
		})
	})))
}

const defaultMaxBodyBytes = 4 << 20 // 4 MiB

func defaultBodyLimit(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodPost, http.MethodPut, http.MethodPatch:
			// У загрузки архивов оформления и фонов свои лимиты (8–25 MiB).
			if r.URL.Path != "/api/panel/settings/appearance" &&
				!strings.HasPrefix(r.URL.Path, "/api/panel/settings/branding/") {
				r.Body = http.MaxBytesReader(w, r.Body, defaultMaxBodyBytes)
			}
		}
		next.ServeHTTP(w, r)
	})
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Referrer-Policy", "strict-origin-when-cross-origin")
		if requestIsHTTPS(r) {
			w.Header().Set("Strict-Transport-Security", "max-age=63072000; includeSubDomains")
		}
		next.ServeHTTP(w, r)
	})
}

// requestIsHTTPS accepts X-Forwarded-Proto only from a loopback peer. This is
// the deployment used by Selfmask and ordinary local reverse proxies; a
// public client cannot spoof the header and alter cookie/HSTS behaviour.
func requestIsHTTPS(r *http.Request) bool {
	if r.TLS != nil {
		return true
	}

	host := r.RemoteAddr
	if parsedHost, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		host = parsedHost
	}
	ip := net.ParseIP(strings.Trim(host, "[]"))
	if ip == nil || !ip.IsLoopback() {
		return false
	}

	proto := r.Header.Get("X-Forwarded-Proto")
	if first, _, _ := strings.Cut(proto, ","); first != "" {
		proto = first
	}
	return strings.EqualFold(strings.TrimSpace(proto), "https")
}

// basePathHandler strips the base path prefix from incoming requests.
// GET /{basePath} → 301 redirect to /{basePath}/
// /{basePath}/... → strip prefix, pass to next handler; anything else → 404
func basePathHandler(basePath string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Exact match without trailing slash → redirect
		if r.URL.Path == basePath {
			http.Redirect(w, r, basePath+"/", http.StatusMovedPermanently)
			return
		}

		prefix := basePath + "/"
		if !strings.HasPrefix(r.URL.Path, prefix) {
			http.NotFound(w, r)
			return
		}

		// Strip base path, keep leading slash
		r.URL.Path = "/" + strings.TrimPrefix(r.URL.Path, prefix)
		r.URL.RawPath = ""
		next.ServeHTTP(w, r)
	})
}
