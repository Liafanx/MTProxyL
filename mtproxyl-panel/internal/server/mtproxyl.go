package server

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/Liafanx/mtproxyl-panel/internal/auth"
	"github.com/Liafanx/mtproxyl-panel/internal/mtproxylctl"
)

// registerMtproxylRoutes wires /api/mtproxyl/* — MTProxyL's host-level features.
// Registered even when the bridge is off, so the frontend gets a clear
// "disabled" answer instead of a 404 it would have to special-case.
func (s *Server) registerMtproxylRoutes(mux *http.ServeMux, jwtSecret []byte) {
	client := s.client
	runner := mtproxylctl.NewRunner()
	telemtURL := s.cfg.Telemt.URL

	protected := func(h http.HandlerFunc) http.Handler {
		return auth.RequireAuth(jwtSecret, h)
	}

	// guard rejects the request when the bridge is off, so each handler below
	// can assume it is enabled.
	guard := func(w http.ResponseWriter) bool {
		if !client.Enabled() {
			writeError(w, http.StatusServiceUnavailable, "mtproxyl_disabled",
				"Интеграция с MTProxyL отключена в конфигурации панели")
			return false
		}
		return true
	}

	// busy rejects a state-changing request while a background operation runs:
	// those rewrite settings files wholesale. Read-only checks are not gated.
	busy := func(w http.ResponseWriter) bool {
		if runner.Busy() {
			writeError(w, http.StatusConflict, "operation_busy",
				"Дождитесь завершения текущей операции MTProxyL")
			return true
		}
		return false
	}

	// Маршрут до Telegram через WARP делит с остальным один runner: включение
	// уводит минуты на разведку, и параллельная правка настроек ему помешала бы.
	s.registerWarpRoutes(mux, jwtSecret, client, runner)
	s.registerDonorRoutes(mux, jwtSecret, client, runner)
	s.registerAwgRoutes(mux, jwtSecret, client, runner)
	s.registerFrontRoutes(mux, jwtSecret, client, runner)
	s.registerCertRoutes(mux, jwtSecret, client, runner)
	s.registerNotificationRoutes(mux, jwtSecret, client)

	mux.Handle("POST /api/mtproxyl/builder", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		var fields map[string]string
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
		if err != nil || json.Unmarshal(body, &fields) != nil || fields == nil {
			writeError(w, 400, "invalid_request", "Ожидается набор параметров установки")
			return
		}
		preview, err := client.BuildInstall(r.Context(), fields)
		if errors.Is(err, mtproxylctl.ErrInstallOptions) {
			writeError(w, 400, "invalid_request", err.Error())
			return
		}
		if err != nil {
			writeCLIError(w, "builder_failed", err)
			return
		}
		writeJSON(w, 200, jsonResponse{OK: true, Data: preview})
	}))
	mux.Handle("GET /api/mtproxyl/changes", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		v, err := client.Changes(r.Context())
		if err != nil {
			writeError(w, http.StatusBadGateway, "changes_failed", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: v})
	}))
	mux.Handle("POST /api/mtproxyl/changes", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Action string `json:"action"`
			ID     string `json:"id"`
		}
		if json.NewDecoder(r.Body).Decode(&req) != nil {
			writeError(w, 400, "invalid_request", "Проверьте действие и номер изменения")
			return
		}
		err := client.ResolveChange(r.Context(), req.Action, req.ID)
		if errors.Is(err, mtproxylctl.ErrChange) {
			writeError(w, 400, "invalid_request", err.Error())
			return
		}
		if err != nil {
			writeCLIError(w, "resolve_failed", err)
			return
		}
		writeJSON(w, 200, jsonResponse{OK: true, Data: true})
	}))

	mux.Handle("GET /api/mtproxyl/doctor", protected(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if !guard(w) {
			return
		}
		report, err := client.Doctor(r.Context())
		if err != nil {
			if errors.Is(err, context.DeadlineExceeded) {
				writeError(w, http.StatusGatewayTimeout, "doctor_timeout", "Время проверки истекло. Повторите диагностику.")
				return
			}
			writeError(w, http.StatusBadGateway, "doctor_failed", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: report})
	}))

	// ── Availability ────────────────────────────────────────────────────────
	// Mode travels with the probe: several features are manager-only, and the UI
	// hides them rather than offering buttons guaranteed to fail.
	mux.Handle("GET /api/mtproxyl/status", protected(func(w http.ResponseWriter, r *http.Request) {
		resp := map[string]any{
			"enabled":   client.Enabled(),
			"operation": runner.Status(),
			"mode":      "",
			// telemt или mtdd: страницы, которых у mtdd нет, панель скрывает.
			"engine_kind": "",
		}
		if client.Enabled() {
			// A failure here must not break the probe: the UI still needs to
			// know the bridge is on, even if the mode could not be read.
			if st, err := client.GetMode(r.Context()); err == nil {
				resp["mode"] = string(st.Mode)
				if st.ToolsOnly && st.Mode == mtproxylctl.ModeReanimator {
					resp["tools_only"] = true
				}
				if r.URL.Query().Get("include") == "mode" {
					resp["mode_status"] = st
				}
				resp["engine_kind"] = st.EngineKind
				if resp["engine_kind"] == "" {
					resp["engine_kind"] = "telemt"
				}
				// The panel talks to one fixed telemt URL chosen at install time;
				// a mode switch does not change it, so the dashboard can show the
				// other engine's data as its own.
				if mismatch := apiEndpointMismatch(telemtURL, st); mismatch != "" {
					resp["api_mismatch"] = mismatch
					resp["api_expected_port"] = st.APIPort
				}
				resp["api_enabled"] = st.APIEnabled
			} else if r.Context().Err() == nil {
				log.Printf("[mtproxyl] could not read mode: %s", err)
			}
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: resp})
	}))

	// ── Operation slot ──────────────────────────────────────────────────────
	// Closing the log panel has to reach the server: the slot is shared between
	// tabs and survives reloads.
	mux.Handle("POST /api/mtproxyl/operation/dismiss", protected(func(w http.ResponseWriter, r *http.Request) {
		if !runner.Dismiss() {
			writeError(w, http.StatusConflict, "operation_busy",
				"Операция ещё выполняется — дождитесь её завершения")
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Обновление самого MTProxyL ──────────────────────────────────────────
	// Версия CLI живёт вне панели: обновляет себя сам скрипт, панель только
	// показывает, что вышло новое, и нажимает кнопку.
	mux.Handle("GET /api/mtproxyl/update", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		info, err := client.CachedUpdate(r.Context(), r.URL.Query().Get("refresh") == "1")
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: info})
	}))

	mux.Handle("POST /api/mtproxyl/update/apply", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		if busy(w) {
			return
		}
		// Скрипт, не знающий --no-restart, проглотит флаг и уйдёт в exec
		// интерактивного меню — операция провисит до таймаута. Проверка
		// версии заодно подтверждает, что флаг понимают.
		if _, err := client.CachedUpdate(r.Context(), false); err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		started := runner.Start("update:mtproxyl", func(ctx context.Context) (string, error) {
			return client.ApplyUpdate(ctx)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Mode ────────────────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/mode", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.GetMode(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("POST /api/mtproxyl/mode", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Mode string `json:"mode"`
			// Container says what to do with MTProxyL's own container when
			// leaving manager mode. Required for reanimator: the CLI's own
			// default deletes it, and that has to be the user's decision.
			Container string `json:"container"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		mode := mtproxylctl.Mode(req.Mode)
		if !mode.Valid() {
			writeError(w, http.StatusBadRequest, "invalid_mode",
				"Режим должен быть manager или reanimator")
			return
		}
		disposition := mtproxylctl.ContainerDisposition(req.Container)
		if mode == mtproxylctl.ModeReanimator && !disposition.Valid() {
			writeError(w, http.StatusBadRequest, "invalid_container_disposition",
				"Укажите, что делать со своим контейнером: remove, stop или keep")
			return
		}
		// Switching modes rewrites settings and may remove a container or start
		// a full install, so it runs in the background.
		started := runner.Start("mode:"+string(mode), func(ctx context.Context) (string, error) {
			// The cached mode is stale the moment the switch begins, and the UI
			// polls this endpoint throughout — leaving it would report the old
			// mode for seconds after the switch landed.
			defer s.shim.Invalidate()
			s.shim.Invalidate()
			return "", client.SwitchMode(ctx, mode, disposition)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Selfmask ────────────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/selfmask", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.SelfmaskStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	// Settable parameters: the UI edits them, then applies.
	mux.Handle("GET /api/mtproxyl/selfmask/params", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.SelfmaskParams(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	mux.Handle("POST /api/mtproxyl/selfmask/params", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Key   string `json:"key"`
			Value string `json:"value"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateSelfmaskParam(req.Key, req.Value); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_param", "Недопустимый параметр или значение")
			return
		}
		out, err := client.SetSelfmaskParam(r.Context(), req.Key, req.Value)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// Applying provisions nginx and may issue a certificate — minutes, so it is
	// asynchronous like the mode switch. It uses the stored parameters rather
	// than MTProxyL's interactive wizard, which would ignore them.
	mux.Handle("POST /api/mtproxyl/selfmask/apply", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		started := runner.Start("selfmask:apply", client.SelfmaskApply)
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/selfmask/verify", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		out, err := client.SelfmaskVerify(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/selfmask/disable", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.SelfmaskDisable(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("GET /api/mtproxyl/selfmask/nginx-config", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		content, err := client.SelfmaskNginxConfig(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"content": content}})
	}))

	mux.Handle("PUT /api/mtproxyl/selfmask/nginx-config", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Content string `json:"content"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Content == "" || len(req.Content) > 2<<20 {
			writeError(w, http.StatusBadRequest, "invalid_config", "Конфиг должен быть размером от 1 байта до 2 МБ")
			return
		}
		out, err := client.WriteSelfmaskNginxConfig(r.Context(), req.Content)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/selfmask/nginx-config/toggle", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Enabled *bool `json:"enabled"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Enabled == nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Укажите состояние режима")
			return
		}
		enabled := *req.Enabled
		name := "selfmask:nginx-custom-off"
		if enabled {
			name = "selfmask:nginx-custom-on"
		}
		started := runner.Start(name, func(ctx context.Context) (string, error) {
			return client.SetSelfmaskNginxCustom(ctx, enabled)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/selfmask/nginx-config/reset", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		if !runner.Start("selfmask:nginx-custom-reset", func(ctx context.Context) (string, error) {
			return client.ResetSelfmaskNginxCustom(ctx)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/selfmask/nginx-config/test", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.TestSelfmaskNginxConfig(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── WEB Proxy ───────────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/web", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.WebStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("GET /api/mtproxyl/web/params", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.WebParams(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	mux.Handle("POST /api/mtproxyl/web/params", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Key   string `json:"key"`
			Value string `json:"value"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateWebParam(req.Key, req.Value); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_param", "Недопустимый параметр или значение")
			return
		}
		out, err := client.WebSet(r.Context(), req.Key, req.Value)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// Включение переносит listener'ы и может перевыпустить сертификат — это
	// минуты, поэтому асинхронно, как переключение режима.
	mux.Handle("POST /api/mtproxyl/web/enable", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		if !runner.Start("web:enable", client.WebEnable) {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/web/disable", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		if !runner.Start("web:disable", client.WebDisable) {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/web/direct", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Action string `json:"action"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Некорректный JSON")
			return
		}
		if req.Action != "on" && req.Action != "off" {
			writeError(w, http.StatusBadRequest, "invalid_action", "Действие: on или off")
			return
		}
		if !runner.Start("web:direct:"+req.Action, func(ctx context.Context) (string, error) {
			return client.WebDirect(ctx, req.Action)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/web/mode", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Mode string `json:"mode"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Некорректный JSON")
			return
		}
		if req.Mode != "web" && req.Mode != "combined" {
			writeError(w, http.StatusBadRequest, "invalid_mode", "Режим: web или combined")
			return
		}
		if !runner.Start("web:mode:"+req.Mode, func(ctx context.Context) (string, error) {
			return client.WebMode(ctx, req.Mode)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/web/sync", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		out, err := client.WebSync(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("GET /api/mtproxyl/web/links", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		out, err := client.WebLinks(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("GET /api/mtproxyl/web/haproxy-config", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		out, err := client.WebHAProxyConfig(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Настройки MTProxyL ──────────────────────────────────────────────────
	// Живут в settings.conf, а не в конфиге движка: в Manager тот примонтирован
	// только для чтения.
	mux.Handle("GET /api/mtproxyl/settings", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.Settings(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	mux.Handle("POST /api/mtproxyl/settings", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Key   string `json:"key"`
			Value string `json:"value"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateSetting(req.Key, req.Value); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_param", "Недопустимый параметр или значение")
			return
		}
		out, err := client.SetSetting(r.Context(), req.Key, req.Value)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Пользователи (секреты MTProxyL) ─────────────────────────────────────
	// В Manager движок не может записать пользователя («Device or resource busy»),
	// владелец здесь MTProxyL — панель ходит через его CLI.
	// Всё закрыто busy(): восстановление бэкапа переписывает secrets.conf целиком.
	mux.Handle("GET /api/mtproxyl/users", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.CachedUsers(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	// Экспорт с лимитами — в обоих режимах: файл из реаниматора импортируется
	// в менеджер как есть.
	// Заголовок Authorization к API движка: наружу отдаём только «задан или нет».
	mux.Handle("GET /api/mtproxyl/api-auth", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		set, err := client.APIAuthSet(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]bool{"set": set}})
	}))

	mux.Handle("POST /api/mtproxyl/api-auth", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Value string `json:"value"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetAPIAuth(r.Context(), strings.TrimSpace(req.Value))
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("GET /api/mtproxyl/panel-access", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		info, err := client.PanelAccess(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: info})
	}))

	mux.Handle("POST /api/mtproxyl/panel-access", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Guarded  bool   `json:"guarded"`
			Action   string `json:"action"`
			Port     int    `json:"port"`
			BasePath string `json:"base_path"`
			Username string `json:"username"`
			Password string `json:"password"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		var (
			out string
			err error
		)
		switch req.Action {
		case "port":
			out, err = client.SetPanelPort(r.Context(), req.Port, req.Guarded)
		case "path":
			out, err = client.SetPanelPath(r.Context(), req.BasePath, req.Guarded)
		case "user":
			out, err = client.SetPanelUser(r.Context(), req.Username)
		case "password":
			out, err = client.SetPanelPassword(r.Context(), req.Password)
		default:
			writeError(w, http.StatusBadRequest, "invalid_request", "Неизвестное действие")
			return
		}
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("GET /api/mtproxyl/users/export", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		body, err := client.ExportSecrets(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("Content-Disposition", `attachment; filename="mtproxyl-secrets.csv"`)
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(body))
	}))

	mux.Handle("POST /api/mtproxyl/users/import", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Body string `json:"body"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if len(req.Body) > 1024*1024 {
			writeError(w, http.StatusBadRequest, "too_large", "Файл больше 1 МБ")
			return
		}
		if strings.TrimSpace(req.Body) == "" {
			writeError(w, http.StatusBadRequest, "empty_body", "Пустой файл")
			return
		}
		out, err := client.ImportSecrets(r.Context(), req.Body)
		s.shim.InvalidateSnapshot()
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Label  string `json:"label"`
			Secret string `json:"secret"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.AddSecret(r.Context(), req.Label, req.Secret)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("DELETE /api/mtproxyl/users/{label}", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.RemoveSecret(r.Context(), r.PathValue("label"))
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/limits", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var limits mtproxylctl.SecretLimits
		if err := json.NewDecoder(r.Body).Decode(&limits); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetSecretLimits(r.Context(), r.PathValue("label"), limits)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// Скорость на пользователя ([access.user_rate_limits]), бит/с.
	mux.Handle("POST /api/mtproxyl/users/{label}/rate", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Up   int64 `json:"up_bps"`
			Down int64 `json:"down_bps"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetSecretRate(r.Context(), r.PathValue("label"), req.Up, req.Down)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/devices", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			MaxDevices int64 `json:"max_devices"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateSecretLabel(r.PathValue("label")); err != nil || req.MaxDevices < 0 || req.MaxDevices > 1_000_000 {
			writeError(w, http.StatusBadRequest, "invalid_request", "Лимит устройств: от 0 до 1000000")
			return
		}
		out, err := client.SetSecretDevices(r.Context(), r.PathValue("label"), req.MaxDevices)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Поля mtdd на пользователя: домен FakeTLS и ловушка ──────────────────
	// Поля необязательные: панель шлёт только изменённые, чтобы не трогать
	// остальные при правке карточки.
	mux.Handle("POST /api/mtproxyl/users/{label}/mtdd", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			TLSDomain *string `json:"tls_domain"`
			Canary    *bool   `json:"canary"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		label := r.PathValue("label")
		if err := mtproxylctl.ValidateSecretLabel(label); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", err.Error())
			return
		}
		var out string
		if req.TLSDomain != nil {
			o, err := client.SetSecretDomain(r.Context(), label, *req.TLSDomain)
			if err != nil {
				writeCLIError(w, "mtproxyl_error", err)
				return
			}
			out = o
		}
		if req.Canary != nil {
			o, err := client.SetSecretCanary(r.Context(), label, *req.Canary)
			if err != nil {
				writeCLIError(w, "mtproxyl_error", err)
				return
			}
			out = o
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Временная подмена рекламного тега mtdd (/v1/ad-tag) ─────────────────
	mux.Handle("GET /api/mtproxyl/mtdd/ad-tag", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		doc, err := client.GetMtddAdTag(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
	}))
	mux.Handle("POST /api/mtproxyl/mtdd/ad-tag", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			AdTag string `json:"ad_tag"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetMtddAdTag(r.Context(), req.AdTag)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("DELETE /api/mtproxyl/mtdd/ad-tag", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.ResetMtddAdTag(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Журнал изменений mtdd (/v1/events) ──────────────────────────────────
	mux.Handle("GET /api/mtproxyl/mtdd/events", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		limit := 50
		if v := r.URL.Query().Get("limit"); v != "" {
			n, err := strconv.Atoi(v)
			if err != nil || n < 1 || n > 256 {
				writeError(w, http.StatusBadRequest, "invalid_request", "limit: 1..256")
				return
			}
			limit = n
		}
		doc, err := client.GetMtddEvents(r.Context(), limit)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
	}))

	// ── VLESS (Xray-core): весь трафик движка через локальный SOCKS5 ────────
	mux.Handle("GET /api/mtproxyl/vless", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		doc, err := client.GetVlessStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
	}))
	startAndFlush := func(w http.ResponseWriter, name string, action func(context.Context) (string, error)) {
		accepted := make(chan struct{})
		if !runner.Start(name, func(ctx context.Context) (string, error) {
			<-accepted
			defer s.shim.InvalidateSnapshot()
			return action(ctx)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		defer close(accepted)
		response, err := json.Marshal(jsonResponse{OK: true, Data: runner.Status()})
		if err != nil {
			writeError(w, http.StatusInternalServerError, "invalid_operation_status", "Не удалось прочитать состояние операции")
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Content-Length", strconv.Itoa(len(response)))
		w.WriteHeader(http.StatusAccepted)
		_, _ = w.Write(response)
		_ = http.NewResponseController(w).Flush()
	}
	for pattern, action := range map[string]string{
		"GET /api/mtproxyl/vless/config":        "show",
		"POST /api/mtproxyl/vless/config/check": "check",
		"PUT /api/mtproxyl/vless/config":        "write",
	} {
		mux.Handle(pattern, protected(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Cache-Control", "no-store")
			if !guard(w) || busy(w) {
				return
			}
			var body []byte
			if action != "show" {
				var err error
				body, err = io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
				if err != nil {
					writeError(w, http.StatusRequestEntityTooLarge, "invalid_request", "Размер запроса ограничен 1 МиБ")
					return
				}
				if !json.Valid(body) {
					writeError(w, http.StatusBadRequest, "invalid_request", "Некорректный JSON")
					return
				}
			}
			doc, err := client.VlessConfig(r.Context(), action, body)
			if err != nil {
				var cmdErr *mtproxylctl.CommandError
				if errors.As(err, &cmdErr) && cmdErr.Output != "" {
					if exit, ok := cmdErr.Err.(interface{ ExitCode() int }); ok && exit.ExitCode() == 3 {
						writeError(w, http.StatusConflict, "config_changed", cmdErr.Output)
						return
					}
					if !strings.Contains(cmdErr.Output, "sudo:") {
						writeError(w, http.StatusUnprocessableEntity, "vless_config_failed", cmdErr.Output)
						return
					}
				}
				writeCLIError(w, "vless_config_failed", err)
				return
			}
			writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
		}))
	}
	mux.Handle("POST /api/mtproxyl/vless/dante", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Port *int `json:"port"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Port == nil || *req.Port < 0 || *req.Port > 65535 {
			writeError(w, http.StatusBadRequest, "invalid_request", "Укажите порт Dante 1–65535 или 0 для отключения")
			return
		}
		out, err := client.VlessDante(r.Context(), *req.Port)
		if err != nil {
			writeCLIError(w, "vless_dante_failed", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/on", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Force   bool `json:"force"`
			AllowME bool `json:"allow_disable_me"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil && err != io.EOF {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		startAndFlush(w, "vless:on", func(ctx context.Context) (string, error) {
			return client.VlessOn(ctx, req.Force, req.AllowME)
		})
	}))
	mux.Handle("POST /api/mtproxyl/vless/off", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		startAndFlush(w, "vless:off", client.VlessOff)
	}))
	mux.Handle("GET /api/mtproxyl/vless/test", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		doc, err := client.VlessTest(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
	}))
	mux.Handle("POST /api/mtproxyl/vless/links", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			URI  string `json:"uri"`
			Name string `json:"name"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.VlessLinkAdd(r.Context(), req.URI, req.Name)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/links/{id}/use", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.VlessLinkUse(r.Context(), r.PathValue("id"))
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("DELETE /api/mtproxyl/vless/links/{id}", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.VlessLinkRemove(r.Context(), r.PathValue("id"))
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/sub", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			URL string `json:"url"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.VlessSubSet(r.Context(), req.URL)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/sub/refresh", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.VlessSubRefresh(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("DELETE /api/mtproxyl/vless/sub", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.VlessSubOff(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/hwid", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Action string `json:"action"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)
		out, err := client.VlessHwid(r.Context(), req.Action)
		if err != nil {
			writeCLIError(w, "vless_hwid_failed", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/vless/sub/ua", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			UA string `json:"ua"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)
		out, err := client.VlessSubUA(r.Context(), req.UA)
		if err != nil {
			writeError(w, http.StatusBadRequest, "vless_ua_invalid", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/vless/update", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.VlessUpdate(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/rollback", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.VlessRollback(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))
	mux.Handle("POST /api/mtproxyl/vless/recover", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		startAndFlush(w, "vless:recover", client.VlessRecover)
	}))

	// ── Уникальные IP mtdd (seen/active, HyperLogLog) ───────────────────────
	mux.Handle("GET /api/mtproxyl/mtdd/ips", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		doc, err := client.GetMtddIPStats(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
	}))

	// ── Подозрительные адреса mtdd (/v1/suspects) ───────────────────────────
	// Жёсткий блок — записи в общей «Блокировке IP», мягкий — теневой бан mtdd.
	mux.Handle("GET /api/mtproxyl/mtdd/suspects", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		doc, err := client.GetMtddSuspects(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: doc})
	}))
	mux.Handle("POST /api/mtproxyl/mtdd/suspects", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Action string `json:"action"`
			Score  int    `json:"score"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if (req.Action == "ban" && (req.Score < 0 || req.Score > 100)) ||
			(req.Action == "block" && (req.Score < 1 || req.Score > 100)) {
			writeError(w, http.StatusBadRequest, "invalid_request", "score: ban 0–100, block 1–100")
			return
		}
		var out string
		var err error
		switch req.Action {
		case "on":
			out, err = client.SetMtddSuspectsEnabled(r.Context(), true)
		case "off":
			out, err = client.SetMtddSuspectsEnabled(r.Context(), false)
		case "ban":
			out, err = client.SetMtddSuspectsBan(r.Context(), req.Score)
		case "block":
			out, err = client.MtddSuspectsBlock(r.Context(), req.Score)
		case "unblock":
			out, err = client.MtddSuspectsUnblock(r.Context())
		default:
			writeError(w, http.StatusBadRequest, "invalid_request", "action: on, off, ban, block или unblock")
			return
		}
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Медиа-лимиты mtdd ───────────────────────────────────────────────────
	// Встроенный лимит загрузок mtdd, отдельно от шейпинга MTProxyL. У telemt
	// его нет: CLI отвечает ошибкой, и страница раздел не показывает.
	mux.Handle("GET /api/mtproxyl/media", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		m, err := client.GetMediaLimits(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: m})
	}))
	mux.Handle("POST /api/mtproxyl/media", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req mtproxylctl.MediaLimitsInput
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetMediaLimitsConfig(r.Context(), req)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// Израсходованную квоту считает движок — сбрасывает её тоже он.
	mux.Handle("POST /api/mtproxyl/users/{label}/reset-quota", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.ResetQuota(r.Context(), r.PathValue("label"))
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/adtag", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			AdTag string `json:"ad_tag"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetSecretAdTag(r.Context(), r.PathValue("label"), req.AdTag)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/note", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Note string `json:"note"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SetSecretNote(r.Context(), r.PathValue("label"), req.Note)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/toggle", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Enabled bool `json:"enabled"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.ToggleSecret(r.Context(), r.PathValue("label"), req.Enabled)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/rotate", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.RotateSecret(r.Context(), r.PathValue("label"))
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/users/{label}/rename", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			To string `json:"to"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.RenameSecret(r.Context(), r.PathValue("label"), req.To)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		s.shim.InvalidateSnapshot()
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Backups ─────────────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/backups", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.ListBackups(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	mux.Handle("POST /api/mtproxyl/backups", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Password string `json:"password"`
		}
		if r.ContentLength != 0 {
			if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil || req.Password == "" {
				writeError(w, 400, "invalid_password", "Укажите пароль архива")
				return
			}
		}
		name, err := client.CreateProtectedBackup(r.Context(), req.Password)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"name": name}})
	}))

	verifyBackup := protected(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		if !guard(w) {
			return
		}
		var req struct {
			Password string `json:"password"`
		}
		if r.Method == http.MethodPost {
			if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&req); err != nil {
				writeError(w, 400, "invalid_request", "Проверьте пароль архива")
				return
			}
		}
		result, err := client.VerifyBackup(r.Context(), r.PathValue("name"), req.Password)
		if errors.Is(err, mtproxylctl.ErrInvalidBackupName) {
			writeError(w, http.StatusBadRequest, "invalid_backup", "Недопустимое имя архива")
			return
		}
		if err != nil {
			writeError(w, http.StatusBadGateway, "verify_failed", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: result})
	})
	mux.Handle("GET /api/mtproxyl/backups/{name}/verify", verifyBackup)
	mux.Handle("POST /api/mtproxyl/backups/{name}/verify", verifyBackup)

	mux.Handle("POST /api/mtproxyl/backups/restore", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req mtproxylctl.BackupRestore
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&req); err != nil || req.Validate() != nil {
			writeError(w, 400, "invalid_backup_name", "Проверьте имя архива, пароль и выбранный раздел")
			return
		}
		started := runner.Start("backup:restore", func(ctx context.Context) (string, error) {
			return client.RestoreChecked(ctx, req)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Ограничение скорости клиентов ────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/shaping", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.ShapingStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))
	mux.Handle("POST /api/mtproxyl/shaping", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req mtproxylctl.ShapingConfig
		decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 65536))
		decoder.DisallowUnknownFields()
		if err := decoder.Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректные параметры ограничения скорости")
			return
		}
		if err := mtproxylctl.ValidateShapingConfig(req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", err.Error())
			return
		}
		out, err := client.ApplyShaping(r.Context(), req)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── NFT limiter, iOS fixes, Zapret2 ─────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/nft", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.NftStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("GET /api/mtproxyl/nft/zapret2/exclusions", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		entries, err := client.Zapret2Exclusions(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: entries})
	}))

	mux.Handle("POST /api/mtproxyl/nft/zapret2", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var change mtproxylctl.Zapret2Change
		if err := json.NewDecoder(r.Body).Decode(&change); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := change.Validate(); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_zapret2_change", err.Error())
			return
		}
		if !runner.Start("nft:zapret2:"+change.Action, func(ctx context.Context) (string, error) {
			return client.ChangeZapret2(ctx, change)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// Parameters are stored, not applied: the caller runs an action afterwards,
	// mirroring how MTProxyL's own menu separates the two steps.
	mux.Handle("POST /api/mtproxyl/nft/params", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Key   string `json:"key"`
			Value string `json:"value"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateNftParam(req.Key, req.Value); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_param", "Недопустимый параметр или значение")
			return
		}
		out, err := client.SetNftParam(r.Context(), req.Key, req.Value)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// Applying rules can take a while (Zapret2 downloads a bundle), so these run
	// in the background like the other long operations.
	mux.Handle("POST /api/mtproxyl/nft/action", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Action string `json:"action"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		action := mtproxylctl.NftAction(req.Action)
		if !mtproxylctl.ValidNftAction(action) {
			writeError(w, http.StatusBadRequest, "invalid_action", "Неизвестное действие")
			return
		}
		started := runner.Start("nft:"+req.Action, func(ctx context.Context) (string, error) {
			return client.RunNftAction(ctx, action)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/nft/preset", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Preset string `json:"preset"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if req.Preset != "classic" && req.Preset != "smart" && req.Preset != "smart_dec2026" {
			writeError(w, http.StatusBadRequest, "invalid_preset", "Режим: classic, smart или smart_dec2026")
			return
		}
		preset := req.Preset
		started := runner.Start("nft:preset:"+preset, func(ctx context.Context) (string, error) {
			out, err := client.NftPreset(ctx, preset)
			if err != nil {
				return out, err
			}
			// При сбросе дефолтов активного Smart Limiter December 2026 сразу переприменяем правила.
			if preset == "smart_dec2026" {
				if st, stErr := client.NftStatus(ctx); stErr == nil &&
					st.Nft.Mode == "smart_dec2026" &&
					(st.Nft.Enabled || st.Nft.ServiceActive) &&
					!st.Zapret2.ServiceActive {
					applyOut, applyErr := client.RunNftAction(ctx, mtproxylctl.NftApply)
					if applyOut != "" {
						out = out + "\n" + applyOut
					}
					return out, applyErr
				}
			}
			return out, nil
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Блокировка IP адресов ───────────────────────────────────────────────
	// Правила живут в ядре, а список — в файле, поэтому работает в обоих
	// режимах и не зависит от конфига движка.
	mux.Handle("GET /api/mtproxyl/ipblock", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.IPBlockStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("GET /api/mtproxyl/ipblock/hits", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		hits, err := client.IPBlockHits(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]any{"hits": hits}})
	}))

	// Отдаём файл как есть — с комментариями, чтобы его можно было перенести
	// на другой сервер и загрузить обратно без потерь.
	mux.Handle("GET /api/mtproxyl/ipblock/export", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		body, err := client.IPBlockExport(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("Content-Disposition", `attachment; filename="mtproxyl-blocklist.txt"`)
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(body))
	}))

	mux.Handle("POST /api/mtproxyl/ipblock", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Entry   string `json:"entry"`
			Comment string `json:"comment"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateBlockEntry(req.Entry); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_entry", err.Error())
			return
		}
		if err := mtproxylctl.ValidateBlockComment(req.Comment); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_comment", err.Error())
			return
		}
		out, err := client.IPBlockAdd(r.Context(), req.Entry, req.Comment)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	removeBlock := protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		entry := r.PathValue("entry")
		if entry == "" {
			entry = r.URL.Query().Get("entry")
		}
		if err := mtproxylctl.ValidateBlockEntry(entry); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_entry", err.Error())
			return
		}
		out, err := client.IPBlockRemove(r.Context(), entry)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	})
	mux.Handle("DELETE /api/mtproxyl/ipblock", removeBlock)
	mux.Handle("DELETE /api/mtproxyl/ipblock/{entry}", removeBlock)

	mux.Handle("POST /api/mtproxyl/ipblock/state", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Enabled *bool  `json:"enabled"`
			Action  string `json:"action"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		var out string
		var err error
		if req.Action != "" {
			out, err = client.IPBlockSetAction(r.Context(), req.Action)
			if err != nil {
				writeError(w, http.StatusBadRequest, "invalid_action", err.Error())
				return
			}
		}
		if req.Enabled != nil {
			out, err = client.IPBlockSetEnabled(r.Context(), *req.Enabled)
			if err != nil {
				writeCLIError(w, "mtproxyl_error", err)
				return
			}
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/ipblock/import", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Body string `json:"body"`
			Mode string `json:"mode"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if len(req.Body) > 256*1024 {
			writeError(w, http.StatusBadRequest, "too_large", "Список больше 256 КБ")
			return
		}
		if strings.TrimSpace(req.Body) == "" {
			writeError(w, http.StatusBadRequest, "empty_body", "Пустой список")
			return
		}
		out, err := client.IPBlockImport(r.Context(), req.Body, req.Mode)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Geoblock ────────────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/geoblock", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.GeoblockList(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	// ── Версия движка ───────────────────────────────────────────────────────
	// Управляет версией сам скрипт; панель показывает, что стоит и что есть,
	// и нажимает кнопку. Установка и откат идут через runner: скачивание и
	// перезапуск движка в один HTTP-запрос не укладываются.
	mux.Handle("POST /api/mtproxyl/web/tls", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Cert string `json:"cert"`
			Key  string `json:"key"`
			Off  bool   `json:"off"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if !runner.Start("web:tls", func(ctx context.Context) (string, error) { return client.WebTLS(ctx, req.Cert, req.Key, req.Off) }) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("GET /api/mtproxyl/engine/kind/plan", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		plan, err := client.EngineKindPlan(r.Context(), r.URL.Query().Get("kind"))
		if err != nil {
			writeError(w, http.StatusBadRequest, "engine_plan_failed", err.Error())
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: plan})
	}))
	mux.Handle("POST /api/mtproxyl/engine/kind", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			MtddChannel string `json:"mtdd_channel"`
			Kind        string `json:"kind"`
			Confirm     bool   `json:"confirm"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil || !req.Confirm || !mtproxylctl.ValidEngineSwitch(req.Kind, req.MtddChannel) {
			writeError(w, http.StatusBadRequest, "invalid_request", "Проверьте движок, канал mtdd и подтверждение смены")
			return
		}
		if !runner.Start("engine:kind", func(ctx context.Context) (string, error) {
			return client.EngineKindSwitch(ctx, req.Kind, req.MtddChannel)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("GET /api/mtproxyl/engine/versions", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		v, err := client.EngineVersions(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: v})
	}))

	mux.Handle("POST /api/mtproxyl/engine/update", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Tag string `json:"tag"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateEngineTag(req.Tag); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_tag", err.Error())
			return
		}
		tag := req.Tag
		started := runner.Start("engine:update", func(ctx context.Context) (string, error) {
			return client.EngineUpdate(ctx, tag)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("GET /api/mtproxyl/engine/cleanup", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		preview, err := client.EngineCleanupPreview(r.Context())
		if err != nil {
			writeCLIError(w, "engine_cleanup_failed", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: preview})
	}))

	mux.Handle("POST /api/mtproxyl/engine/cleanup", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Confirm bool `json:"confirm"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&req); err != nil || !req.Confirm {
			writeError(w, http.StatusBadRequest, "confirmation_required", "Подтвердите удаление неиспользуемых образов")
			return
		}
		if !runner.Start("engine:cleanup", client.EngineCleanup) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/engine/service-name", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Naming string `json:"naming"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if req.Naming != "random" && req.Naming != "standard" {
			writeError(w, http.StatusBadRequest, "invalid_request", "Имя службы: random или standard")
			return
		}
		naming := req.Naming
		if !runner.Start("engine:service-name:"+naming, func(ctx context.Context) (string, error) {
			return client.EngineServiceName(ctx, naming)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/engine/rollback", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		// Пустой tag — «на предыдущую»: у бинарного движка это единственная
		// форма, у docker можно назвать конкретный образ с диска.
		var req struct {
			Tag string `json:"tag"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if strings.TrimSpace(req.Tag) != "" {
			if err := mtproxylctl.ValidateEngineTag(req.Tag); err != nil {
				writeError(w, http.StatusBadRequest, "invalid_tag", err.Error())
				return
			}
		}
		tag := req.Tag
		started := runner.Start("engine:rollback", func(ctx context.Context) (string, error) {
			return client.EngineRollback(ctx, tag)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Дата-центры и перезапуск движка при их падении ─────────────────────
	mux.Handle("GET /api/mtproxyl/dc", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.DCStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	// ── Накопленная статистика ──────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/stats", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.Stats(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("POST /api/mtproxyl/stats/reset", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Scope string `json:"scope"`
			Label string `json:"label"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.StatsReset(r.Context(), req.Scope, req.Label)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// Adding a country downloads its CIDR ranges, which is slow on first use.
	mux.Handle("POST /api/mtproxyl/geoblock", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Country string `json:"country"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateCountryCode(req.Country); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_country", "Код страны: две буквы")
			return
		}
		code := req.Country
		started := runner.Start("geoblock:add:"+code, func(ctx context.Context) (string, error) {
			return client.GeoblockAdd(ctx, code)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("PUT /api/mtproxyl/geoblock/mode", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Mode string `json:"mode"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateGeoblockMode(req.Mode); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_mode", "Режим: blacklist или whitelist")
			return
		}
		mode := req.Mode
		started := runner.Start("geoblock:mode:"+mode, func(ctx context.Context) (string, error) {
			return client.GeoblockSetMode(ctx, mode)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/geoblock/reapply", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		started := runner.Start("geoblock:reapply", func(ctx context.Context) (string, error) {
			return client.GeoblockReapply(ctx)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("DELETE /api/mtproxyl/geoblock/{country}", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		code := r.PathValue("country")
		if err := mtproxylctl.ValidateCountryCode(code); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_country", "Код страны: две буквы")
			return
		}
		out, err := client.GeoblockRemove(r.Context(), code)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Proxy control ───────────────────────────────────────────────────────
	// Работает в обоих режимах: CLI сам решает, что запускать. Унаследованный
	// /api/telemt/restart дёргает systemctl и в Manager бесполезен.
	mux.Handle("POST /api/mtproxyl/proxy/{action}", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		action := mtproxylctl.ProxyAction(r.PathValue("action"))
		if !action.Valid() {
			writeError(w, http.StatusBadRequest, "invalid_action",
				"Действие должно быть start, stop или restart")
			return
		}
		started := runner.Start("proxy:"+string(action), func(ctx context.Context) (string, error) {
			// Состояние движка меняется — закэшированный ответ mode --json
			// сообщал бы прежнее running ещё несколько секунд.
			defer s.shim.Invalidate()
			return client.ControlProxy(ctx, action)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// ── Traffic ─────────────────────────────────────────────────────────────
	// Работает в обоих режимах: в реаниматоре CLI берёт числа у цели.
	mux.Handle("GET /api/mtproxyl/traffic", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		rep, err := client.Traffic(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: rep})
	}))

	// ── Upstream routes ─────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/upstreams", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.UpstreamList(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	// Свой AWG и WARP работают поверх таблицы маршрутов: без них страница
	// показывала бы только Direct, хотя Telegram идёт туннелем.
	mux.Handle("GET /api/mtproxyl/upstreams/overlay", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.UpstreamOverlayList(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	// Старые клиенты ждут вывод команды, панель получает подтверждение до перезапуска.
	applyUpstream := func(w http.ResponseWriter, r *http.Request, action string, run func(context.Context) (string, error)) {
		if r.URL.Query().Get("async") == "1" {
			startAndFlush(w, "upstream:"+action, run)
			return
		}
		out, err := run(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}

	mux.Handle("POST /api/mtproxyl/upstreams", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var spec mtproxylctl.UpstreamSpec
		if err := json.NewDecoder(r.Body).Decode(&spec); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		spec = spec.WithoutUnusedFields()
		if err := spec.Validate(); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_upstream", err.Error())
			return
		}
		applyUpstream(w, r, "add", func(ctx context.Context) (string, error) {
			return client.UpstreamAdd(ctx, spec)
		})
	}))

	mux.Handle("DELETE /api/mtproxyl/upstreams/{name}", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		name := r.PathValue("name")
		if err := mtproxylctl.ValidateUpstreamName(name); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_upstream", "Недопустимое имя маршрута")
			return
		}
		applyUpstream(w, r, "remove", func(ctx context.Context) (string, error) {
			return client.UpstreamRemove(ctx, name)
		})
	}))

	mux.Handle("POST /api/mtproxyl/upstreams/{name}/toggle", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		name := r.PathValue("name")
		if err := mtproxylctl.ValidateUpstreamName(name); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_upstream", "Недопустимое имя маршрута")
			return
		}
		var req struct {
			Enabled bool `json:"enabled"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		applyUpstream(w, r, "toggle", func(ctx context.Context) (string, error) {
			return client.UpstreamToggle(ctx, name, req.Enabled)
		})
	}))

	mux.Handle("POST /api/mtproxyl/upstreams/{name}/test", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		name := r.PathValue("name")
		if err := mtproxylctl.ValidateUpstreamName(name); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_upstream", "Недопустимое имя маршрута")
			return
		}
		out, err := client.UpstreamTest(r.Context(), name)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Expert catalog ──────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/expert", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.ExpertCatalog(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	mux.Handle("POST /api/mtproxyl/expert", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Section string `json:"section"`
			Key     string `json:"key"`
			Value   string `json:"value"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidateExpertParam(req.Section, req.Key, req.Value); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_param", "Недопустимый параметр или значение")
			return
		}
		out, err := client.SetExpertParam(r.Context(), req.Section, req.Key, req.Value)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("DELETE /api/mtproxyl/expert/{section}/{key}", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		section, key := r.PathValue("section"), r.PathValue("key")
		if err := mtproxylctl.ValidateExpertTarget(section, key); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_param", "Недопустимый параметр")
			return
		}
		out, err := client.ClearExpertParam(r.Context(), section, key)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Addons ──────────────────────────────────────────────────────────────
	// Только PQ-проверка домена и установка инструментов PQ. censorcheck не
	// перенесён намеренно: он выполняет сторонний скрипт из сети.
	mux.Handle("POST /api/mtproxyl/pq-install", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		started := runner.Start("selfmask:pq-install", client.InstallPQTools)
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/pq-check", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Domain string `json:"domain"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		if err := mtproxylctl.ValidatePQDomain(req.Domain); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_domain", "Недопустимый домен")
			return
		}
		out, err := client.PQCheck(r.Context(), req.Domain)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// GeoIP: databases live in a system directory, not the target's config, so
	// installing works the same in manager and reanimator mode.
	mux.Handle("GET /api/mtproxyl/geoip-status", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.GeoIPStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("POST /api/mtproxyl/geoip-install", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		started := runner.Start("geoip:install", func(ctx context.Context) (string, error) {
			defer invalidateGeoIPLookup()
			return client.InstallGeoIP(ctx)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	// Applying rebuilds the engine config once for a whole batch of edits.
	mux.Handle("POST /api/mtproxyl/expert/apply", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.ApplyExpert(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	// ── Super expert ────────────────────────────────────────────────────────
	mux.Handle("GET /api/mtproxyl/superexpert", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		st, err := client.SuperExpertStatus(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: st})
	}))

	mux.Handle("GET /api/mtproxyl/superexpert/config", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		content, err := client.SuperExpertRead(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"content": content}})
	}))

	mux.Handle("PUT /api/mtproxyl/superexpert/config", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Content string `json:"content"`
		}
		// The engine config can be sizeable; cap it so a runaway body cannot be
		// buffered without bound.
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		out, err := client.SuperExpertWrite(r.Context(), req.Content)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/mtproxyl/superexpert/toggle", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var req struct {
			Enabled bool `json:"enabled"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid_request", "Некорректное тело запроса")
			return
		}
		var (
			out string
			err error
		)
		if req.Enabled {
			out, err = client.SuperExpertEnable(r.Context())
		} else {
			out, err = client.SuperExpertDisable(r.Context())
		}
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("GET /api/mtproxyl/backups/{name}/download", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		name := r.PathValue("name")
		// Читаем через привилегированную команду: архив лежит root:600, и
		// прямое открытие файла из-под пользователя панели упиралось в
		// permission denied — кнопка «скачать» отдавала только ошибку.
		data, err := client.ReadBackup(r.Context(), name)
		if err != nil {
			if errors.Is(err, mtproxylctl.ErrInvalidBackupName) {
				writeError(w, http.StatusBadRequest, "invalid_backup_name",
					"Недопустимое имя файла бэкапа")
				return
			}
			if errors.Is(err, mtproxylctl.ErrBackupNotFound) {
				writeError(w, http.StatusNotFound, "not_found", "Бэкап не найден")
				return
			}
			writeCLIError(w, "read_failed", err)
			return
		}

		w.Header().Set("Cache-Control", "no-store")
		if strings.HasSuffix(name, ".enc") {
			w.Header().Set("Content-Type", "application/octet-stream")
		} else {
			w.Header().Set("Content-Type", "application/gzip")
		}
		w.Header().Set("Content-Length", strconv.Itoa(len(data)))
		w.Header().Set("Content-Disposition",
			`attachment; filename="`+filepath.Base(name)+`"`)
		if _, err := w.Write(data); err != nil {
			log.Printf("[mtproxyl] не удалось отдать бэкап %s: %s", name, err)
		}
	}))

	// ── Телеграм-бот ────────────────────────────────────────────────────────
	// Ставит и настраивает бота тот же CLI; панель показывает состояние и
	// нажимает кнопки. Доступно в обоих режимах — бот от режима не зависит,
	// только бэкапы внутри него отключаются в реаниматоре.
	tgbotStatus := func(w http.ResponseWriter, r *http.Request) {
		st, err := client.TgbotStatus(r.Context())
		if err != nil {
			if errors.Is(err, mtproxylctl.ErrTgbotUnsupported) {
				writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]any{
					"supported": false,
					"message": "Установленный MTProxyL не умеет управлять телеграм-ботом — " +
						"обновите его: mtproxyl update",
				}})
				return
			}
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]any{
			"supported": true,
			"status":    st,
			"hint":      mtproxylctl.TgbotTokenHint(),
			"operation": runner.Status(),
		}})
	}

	mux.Handle("GET /api/tgbot/status", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		tgbotStatus(w, r)
	}))

	mux.Handle("GET /api/tgbot/logs", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		lines, _ := strconv.Atoi(r.URL.Query().Get("lines"))
		out, err := client.TgbotLogs(r.Context(), lines)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"lines": out}})
	}))

	// Готовые SOCKS5 для бота: туннель WARP и донор, с проверкой до Telegram.
	mux.Handle("GET /api/tgbot/proxy-candidates", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		list, err := client.TgbotProxyCandidates(r.Context())
		if err != nil {
			// Старый MTProxyL или правило sudo не обновлено — просто без подсказок.
			writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: []mtproxylctl.TgbotSocksCandidate{}})
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: list})
	}))

	// Установка тянет venv и aiogram — это минуты, поэтому она уходит в тот же
	// раннер, что и прочие долгие операции, с журналом по шагам.
	mux.Handle("POST /api/tgbot/install", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var body struct {
			Token string `json:"token"`
			Admin int64  `json:"admin"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Не удалось разобрать запрос")
			return
		}
		token := strings.TrimSpace(body.Token)
		if token != "" {
			if err := mtproxylctl.ValidateTgbotToken(token); err != nil {
				writeError(w, http.StatusBadRequest, "invalid_token", err.Error())
				return
			}
			if body.Admin <= 0 {
				writeError(w, http.StatusBadRequest, "invalid_admin",
					"Нужен числовой Telegram ID администратора")
				return
			}
		} else {
			// Пустые поля — это «переустановить с прежним токеном». Если
			// прежнего нет, скрипту пришлось бы спрашивать, а терминала у него
			// тут не будет: лучше отказать сразу и объяснить, чем оставить
			// операцию висеть.
			st, err := client.TgbotStatus(r.Context())
			if err != nil {
				writeCLIError(w, "mtproxyl_error", err)
				return
			}
			if !st.Configured {
				writeError(w, http.StatusBadRequest, "token_required",
					"Бот ещё не настроен: укажите токен от @BotFather и свой Telegram ID")
				return
			}
		}
		started := runner.Start("tgbot:install", func(ctx context.Context) (string, error) {
			return client.TgbotInstall(ctx, token, body.Admin)
		})
		if !started {
			writeError(w, http.StatusConflict, "operation_busy",
				"Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/tgbot/service", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var body struct {
			Action string `json:"action"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Не удалось разобрать запрос")
			return
		}
		// Обновление кода перекачивает файлы и перезапускает службу — секунды,
		// но не мгновение; остальное быстро.
		out, err := client.TgbotService(r.Context(), body.Action)
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/tgbot/uninstall", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		out, err := client.TgbotUninstall(r.Context())
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]string{"output": out}})
	}))

	mux.Handle("POST /api/tgbot/admins", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var body struct {
			ID     int64 `json:"id"`
			Remove bool  `json:"remove"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Не удалось разобрать запрос")
			return
		}
		if _, err := client.TgbotAdmin(r.Context(), body.ID, !body.Remove); err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		tgbotStatus(w, r)
	}))

	mux.Handle("PUT /api/tgbot/settings", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) || busy(w) {
			return
		}
		var body struct {
			Key   string `json:"key"`
			Value string `json:"value"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&body); err != nil {
			writeError(w, http.StatusBadRequest, "bad_request", "Не удалось разобрать запрос")
			return
		}
		if _, err := client.TgbotSet(r.Context(), body.Key, strings.TrimSpace(body.Value)); err != nil {
			var ce *mtproxylctl.CommandError
			if errors.As(err, &ce) {
				writeCLIError(w, "mtproxyl_error", err)
				return
			}
			writeError(w, http.StatusBadRequest, "invalid_setting", err.Error())
			return
		}
		tgbotStatus(w, r)
	}))
}
