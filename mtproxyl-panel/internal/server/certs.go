package server

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"

	"github.com/Liafanx/mtproxyl-panel/internal/auth"
	"github.com/Liafanx/mtproxyl-panel/internal/mtproxylctl"
)

// registerCertRoutes — инвентаризация, проверка, продление и применение TLS-сертификатов.
func (s *Server) registerCertRoutes(
	mux *http.ServeMux,
	jwtSecret []byte,
	client *mtproxylctl.Client,
	runner *mtproxylctl.Runner,
) {
	protected := func(h http.HandlerFunc) http.Handler {
		return auth.RequireAuth(jwtSecret, h)
	}
	guard := func(w http.ResponseWriter) bool {
		if !client.Enabled() {
			writeError(w, http.StatusServiceUnavailable, "mtproxyl_disabled",
				"Интеграция с MTProxyL отключена в конфигурации панели")
			return false
		}
		return true
	}

	mux.Handle("GET /api/mtproxyl/certs", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		var (
			st  *mtproxylctl.CertsStatus
			err error
		)
		if r.URL.Query().Get("refresh") == "1" {
			st, err = client.RefreshCertsStatus(r.Context())
		} else {
			st, err = client.CertsStatus(r.Context())
		}
		if errors.Is(err, mtproxylctl.ErrCertsUnsupported) {
			writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]any{"supported": false}})
			return
		}
		if err != nil {
			writeCLIError(w, "mtproxyl_error", err)
			return
		}
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: map[string]any{"supported": true, "status": st}})
	}))

	mux.Handle("POST /api/mtproxyl/certs/check", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		if !runner.Start("certs:check", func(ctx context.Context) (string, error) {
			return client.CertsCheck(ctx)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/certs/apply", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		if !runner.Start("certs:apply", func(ctx context.Context) (string, error) {
			return client.CertsApply(ctx)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/certs/renew", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			Force bool `json:"force"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
			writeError(w, http.StatusBadRequest, "bad_request", "Не удалось прочитать JSON запроса")
			return
		}
		op := "certs:renew"
		if req.Force {
			op = "certs:renew-force"
		}
		if !runner.Start(op, func(ctx context.Context) (string, error) {
			return client.CertsRenew(ctx, req.Force)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))

	mux.Handle("POST /api/mtproxyl/certs/repair-renew", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		if !runner.Start("certs:repair-renew", func(ctx context.Context) (string, error) {
			return client.CertsRepairRenew(ctx)
		}) {
			writeError(w, http.StatusConflict, "operation_busy", "Другая операция MTProxyL уже выполняется")
			return
		}
		writeJSON(w, http.StatusAccepted, jsonResponse{OK: true, Data: runner.Status()})
	}))
}
