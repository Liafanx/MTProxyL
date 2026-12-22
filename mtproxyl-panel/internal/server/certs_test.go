package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func TestCertRoutes(t *testing.T) {
	dir := t.TempDir()
	logFile := filepath.Join(dir, "calls.log")
	script := filepath.Join(dir, "mtproxyl.sh")
	body := `#!/bin/sh
echo "$*" >> "` + logFile + `"
if [ "$1" = "certs" ] && [ "$2" = "status" ] && [ "$3" = "--json" ]; then
  echo '{"certs":[{"id":"selfmask","role":"selfmask","title":"Selfmask","domain":"example.org","domains":["example.org"],"mode":"letsencrypt","cert_path":"/etc/letsencrypt/live/example.org/fullchain.pem","exists":true,"key_matches":true,"san_ok":true,"issuer":"Let'\''s Encrypt","not_before":"2026-01-01T00:00:00Z","not_after":"2026-04-01T00:00:00Z","days_left":65,"fingerprint":"AA:BB","live_port":443,"live_check":"match","source_synced":null,"status":"ok","problems":[]}],"renewal":{"certbot_installed":true,"renewal_configs":1,"scheduler":"systemd","scheduler_active":true,"next_run":"tomorrow","deploy_hook_path":"/etc/letsencrypt/renewal-hooks/deploy/mtproxyl-selfmask.sh","deploy_hook_exists":true,"deploy_hook_current":true,"port80_status":"managed","port80_holder":"nginx","letsencrypt_needed":true},"summary":{"total":1,"ok":1,"warn":0,"urgent":0,"error":0,"min_days_left":65,"needs_attention":false}}'
  exit 0
fi
echo "ok: $*"
`
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}

	mux := newMtproxylMux(t, config.MtproxylConfig{
		Enabled:    true,
		ScriptPath: script,
		InstallDir: dir,
	})

	// Без токена — 401.
	req := httptest.NewRequest(http.MethodGet, "/api/mtproxyl/certs", nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 without auth, got %d", rec.Code)
	}

	// GET /api/mtproxyl/certs с авторизацией.
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodGet, "/api/mtproxyl/certs", ""))
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/mtproxyl/certs: %d %s", rec.Code, rec.Body.String())
	}
	var resp struct {
		OK   bool `json:"ok"`
		Data struct {
			Supported bool `json:"supported"`
			Status    struct {
				Summary struct {
					Total int `json:"total"`
					OK    int `json:"ok"`
				} `json:"summary"`
			} `json:"status"`
		} `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if !resp.OK || !resp.Data.Supported || resp.Data.Status.Summary.Total != 1 || resp.Data.Status.Summary.OK != 1 {
		t.Fatalf("unexpected certs response: %+v", resp)
	}

	waitOp := func() {
		t.Helper()
		deadline := time.Now().Add(3 * time.Second)
		for time.Now().Before(deadline) {
			w := httptest.NewRecorder()
			mux.ServeHTTP(w, authedRequest(t, http.MethodGet, "/api/mtproxyl/status", ""))
			if strings.Contains(w.Body.String(), `"phase":"done"`) || strings.Contains(w.Body.String(), `"phase":"failed"`) {
				return
			}
			time.Sleep(20 * time.Millisecond)
		}
		t.Fatal("operation did not finish in time")
	}

	for _, tc := range []struct {
		path string
		body string
		want string
	}{
		{"/api/mtproxyl/certs/check", "", "certs check"},
		{"/api/mtproxyl/certs/apply", "", "certs apply"},
		{"/api/mtproxyl/certs/renew", `{"force":true}`, "certs renew --force"},
		{"/api/mtproxyl/certs/repair-renew", "", "certs repair-renew"},
	} {
		rec = httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, tc.path, tc.body))
		if rec.Code != http.StatusAccepted {
			t.Fatalf("POST %s: expected 202, got %d %s", tc.path, rec.Code, rec.Body.String())
		}
		waitOp()
		logged, err := os.ReadFile(logFile)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(logged), tc.want) {
			t.Fatalf("POST %s: expected %q in log, got %q", tc.path, tc.want, string(logged))
		}
	}
}
