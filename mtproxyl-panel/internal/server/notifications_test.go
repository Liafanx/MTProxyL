package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func TestNotificationRoutes(t *testing.T) {
	dir := t.TempDir()
	stateFile := filepath.Join(dir, "cert-days.txt")
	if err := os.WriteFile(stateFile, []byte("10"), 0o644); err != nil {
		t.Fatal(err)
	}
	soon := time.Now().Add(36 * time.Hour).UTC().Format(time.RFC3339)
	script := filepath.Join(dir, "mtproxyl.sh")
	body := `#!/bin/sh
case "$1:$2:$3" in
  mode:--json:)
    echo '{"mode":"manager","proxy_mode":"mtproto","engine":"binary","engine_kind":"telemt","running":false,"tools_only":false}'
    ;;
  certs:status:--json)
    days=$(cat "` + stateFile + `")
    echo '{"certs":[{"id":"selfmask","role":"selfmask","title":"Selfmask","domain":"example.org","domains":["example.org"],"mode":"letsencrypt","exists":true,"san_ok":true,"days_left":'"$days"',"live_port":443,"live_check":"match","status":"urgent","problems":["Истекает скоро"]}],"renewal":{"certbot_installed":true,"renewal_configs":1,"scheduler":"systemd","scheduler_active":true,"deploy_hook_exists":true,"deploy_hook_current":false,"port80_status":"managed","letsencrypt_needed":true},"summary":{"total":1,"ok":0,"warn":0,"urgent":1,"error":0,"min_days_left":'"$days"',"needs_attention":true}}'
    ;;
  availability:status:--json)
    echo '{"enabled":true,"threshold":50,"result":{"percentage":20,"success_probes":1,"total_probes":5}}'
    ;;
  secret:list:--json)
    echo '[{"label":"alice","enabled":true,"expires":"` + soon + `"}]'
    ;;
  update-check::)
    echo '{"current":"1.8.32","latest":"1.8.33","update_available":true}'
    ;;
  *)
    echo '{}'
    ;;
esac
`
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}

	s := New(&config.Config{
		DataDir: dir,
		Mtproxyl: config.MtproxylConfig{
			Enabled:    true,
			ScriptPath: script,
			InstallDir: dir,
		},
	})
	mux := http.NewServeMux()
	s.registerMtproxylRoutes(mux, testJWTSecret)

	// Без токена — 401.
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/mtproxyl/notifications", nil))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401, got %d", rec.Code)
	}

	// GET собирает все категории (proxy, cert, renewal, availability, user, update).
	get := func(path string) NotificationsResponse {
		t.Helper()
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, authedRequest(t, http.MethodGet, path, ""))
		if w.Code != http.StatusOK {
			t.Fatalf("GET %s: %d %s", path, w.Code, w.Body.String())
		}
		var env struct {
			OK   bool                  `json:"ok"`
			Data NotificationsResponse `json:"data"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &env); err != nil || !env.OK {
			t.Fatalf("decode %s: %v %s", path, err, w.Body.String())
		}
		return env.Data
	}

	got := get("/api/mtproxyl/notifications")
	if got.Unread != 6 || got.MaxSeverity != "error" {
		t.Fatalf("expected 6 unread error notifications, got unread=%d max=%s items=%+v", got.Unread, got.MaxSeverity, got.Items)
	}

	// Помечаем cert:selfmask прочитанным, затем скрываем proxy:stopped.
	ack := func(payload string) NotificationsResponse {
		t.Helper()
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, authedRequest(t, http.MethodPost, "/api/mtproxyl/notifications/ack", payload))
		if w.Code != http.StatusOK {
			t.Fatalf("POST ack %s: %d %s", payload, w.Code, w.Body.String())
		}
		var env struct {
			OK   bool                  `json:"ok"`
			Data NotificationsResponse `json:"data"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &env); err != nil || !env.OK {
			t.Fatalf("decode ack: %v", err)
		}
		return env.Data
	}

	afterRead := ack(`{"id":"cert:selfmask","action":"read"}`)
	if afterRead.Unread != 5 {
		t.Fatalf("expected 5 unread after read, got %d", afterRead.Unread)
	}
	afterDismiss := ack(`{"id":"proxy:stopped","action":"dismiss"}`)
	if afterDismiss.Unread != 4 || afterDismiss.Dismissed != 1 {
		t.Fatalf("expected 4 unread and 1 dismissed, got unread=%d dismissed=%d", afterDismiss.Unread, afterDismiss.Dismissed)
	}

	// Меняем число дней у сертификата -> fingerprint меняется -> снова становится непрочитанным при refresh=1.
	if err := os.WriteFile(stateFile, []byte("5"), 0o644); err != nil {
		t.Fatal(err)
	}
	afterChange := get("/api/mtproxyl/notifications?refresh=1")
	if afterChange.Unread != 5 {
		t.Fatalf("expected cert:selfmask to become unread again on fingerprint change, got unread=%d", afterChange.Unread)
	}

	// Прочитать все + восстановить скрытые.
	afterAll := ack(`{"all":true,"action":"read"}`)
	if afterAll.Unread != 0 || afterAll.MaxSeverity != "none" {
		t.Fatalf("expected 0 unread and none severity, got unread=%d max=%s", afterAll.Unread, afterAll.MaxSeverity)
	}
	afterRestore := ack(`{"all":true,"action":"restore"}`)
	if afterRestore.Dismissed != 0 {
		t.Fatalf("expected 0 dismissed after restore, got %d", afterRestore.Dismissed)
	}
}
