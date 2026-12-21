package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/Liafanx/mtproxyl-panel/internal/auth"
	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

var testJWTSecret = []byte("test-secret-for-mtproxyl-routes")

// newMtproxylMux builds a mux with only the MTProxyL routes registered.
func newMtproxylMux(t *testing.T, cfg config.MtproxylConfig) *http.ServeMux {
	t.Helper()
	s := New(&config.Config{Mtproxyl: cfg})
	mux := http.NewServeMux()
	s.registerMtproxylRoutes(mux, testJWTSecret)
	return mux
}

// authedRequest returns a request carrying a valid session cookie.
func authedRequest(t *testing.T, method, target string, body string) *http.Request {
	t.Helper()
	token, err := auth.GenerateToken("admin", testJWTSecret, time.Hour)
	if err != nil {
		t.Fatalf("GenerateToken: %v", err)
	}
	var r *http.Request
	if body == "" {
		r = httptest.NewRequest(method, target, nil)
	} else {
		r = httptest.NewRequest(method, target, strings.NewReader(body))
		r.Header.Set("Content-Type", "application/json")
	}
	r.AddCookie(&http.Cookie{Name: "session", Value: token})
	return r
}

func TestIPBlockDeleteCIDRQuery(t *testing.T) {
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\nprintf '%s|%s|%s\\n' \"$1\" \"$2\" \"$3\"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodDelete, "/api/mtproxyl/ipblock?entry=188.130.209.0%2F24", ""))
	if rec.Code != http.StatusOK {
		t.Fatalf("delete CIDR: got %d: %s", rec.Code, rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), "block|del|188.130.209.0/24") {
		t.Fatalf("CIDR not passed to CLI: %s", rec.Body.String())
	}
}

func TestMtproxylRoutesRequireAuth(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})

	for _, target := range []string{
		"/api/mtproxyl/status",
		"/api/mtproxyl/doctor",
		"/api/mtproxyl/changes",
		"/api/mtproxyl/backups/mtproxyl-20261221-100000.tar.gz/verify",
		"/api/mtproxyl/mode",
		"/api/mtproxyl/selfmask",
		"/api/mtproxyl/web/haproxy-config",
		"/api/mtproxyl/backups",
		"/api/mtproxyl/backups/mtproxyl-20260101-101010.tar.gz/download",
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, target, nil))
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("%s without auth: got %d, want 401", target, rec.Code)
		}
	}
}

func TestDisabledBridgeReportsUnavailable(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: false})

	// The availability probe still answers, so the UI can hide the features.
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodGet, "/api/mtproxyl/status", ""))
	if rec.Code != http.StatusOK {
		t.Fatalf("status: got %d, want 200", rec.Code)
	}
	var resp struct {
		Data struct {
			Enabled bool `json:"enabled"`
		} `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if resp.Data.Enabled {
		t.Error("enabled = true, want false")
	}

	// Feature routes refuse rather than shelling out.
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodGet, "/api/mtproxyl/mode", ""))
	if rec.Code != http.StatusServiceUnavailable {
		t.Errorf("mode with bridge off: got %d, want 503", rec.Code)
	}
}

func TestDownloadRejectsBadNames(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})

	// Path-escaping names must be refused before any file is opened. They are
	// URL-escaped so they survive as a single path segment to the handler.
	for _, name := range []string{
		"..%2f..%2fetc%2fshadow",
		"%2fetc%2fpasswd",
		"settings.conf",
		"pre-migrate-1700000000.tar.gz",
		"mtproxyl-20260101-101010.tar.gz%20;%20id",
	} {
		target := "/api/mtproxyl/backups/" + name + "/download"
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodGet, target, ""))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("download %q: got %d, want 400", name, rec.Code)
		}
	}
}

func TestDownloadServesValidBackup(t *testing.T) {
	dir := t.TempDir()
	cfg := config.MtproxylConfig{Enabled: true, InstallDir: dir}
	mustWriteBackup(t, cfg.BackupDir(), "mtproxyl-20260101-101010.tar.gz", "payload")

	mux := newMtproxylMux(t, withBackupCatScript(t, cfg))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodGet,
		"/api/mtproxyl/backups/mtproxyl-20260101-101010.tar.gz/download", ""))

	if rec.Code != http.StatusOK {
		t.Fatalf("got %d, want 200 (body: %s)", rec.Code, rec.Body.String())
	}
	if got := rec.Body.String(); got != "payload" {
		t.Errorf("body = %q, want %q", got, "payload")
	}
	if cd := rec.Header().Get("Content-Disposition"); !strings.Contains(cd, "mtproxyl-20260101-101010.tar.gz") {
		t.Errorf("Content-Disposition = %q", cd)
	}
}

func TestDownloadMissingBackupIs404(t *testing.T) {
	mux := newMtproxylMux(t, withBackupCatScript(t,
		config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()}))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodGet,
		"/api/mtproxyl/backups/mtproxyl-20991231-235959.tar.gz/download", ""))
	if rec.Code != http.StatusNotFound {
		t.Errorf("got %d, want 404", rec.Code)
	}
}

func TestSwitchModeRejectsInvalidMode(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})

	for _, body := range []string{`{"mode":"root"}`, `{"mode":""}`, `{"mode":"MANAGER"}`} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/mode", body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("mode %s: got %d, want 400", body, rec.Code)
		}
	}

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/mode", `not json`))
	if rec.Code != http.StatusBadRequest {
		t.Errorf("malformed body: got %d, want 400", rec.Code)
	}
}

func TestRestoreRejectsBadNameBeforeStarting(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})

	for _, body := range []string{
		`{"name":"../../etc/shadow"}`,
		`{"name":"settings.conf"}`,
		`{"name":""}`,
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/backups/restore", body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("restore %s: got %d, want 400", body, rec.Code)
		}
	}
}

func TestEscapedTraversalCannotEscapeBackupDir(t *testing.T) {
	// Belt-and-braces: even a name that survives URL decoding as a traversal
	// must not resolve outside the backup directory.
	dir := t.TempDir()
	cfg := config.MtproxylConfig{Enabled: true, InstallDir: dir}
	mux := newMtproxylMux(t, cfg)

	target := "/api/mtproxyl/backups/" + url.PathEscape("../../../etc/passwd") + "/download"
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodGet, target, ""))
	if rec.Code != http.StatusBadRequest {
		t.Errorf("got %d, want 400 (body: %s)", rec.Code, rec.Body.String())
	}
}

// withBackupCatScript points the config at a stub that implements the one
// command the download handler now uses.
//
// The handler no longer opens the archive itself: backups are written
// root-owned with mode 600, so it reads them through MTProxyL's privileged
// CLI. Tests have to go the same way, or they would prove nothing about the
// path that actually runs.
func withBackupCatScript(t *testing.T, cfg config.MtproxylConfig) config.MtproxylConfig {
	t.Helper()
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	body := `#!/bin/bash
if [ "$1" = backup ] && [ "$2" = cat ]; then
  case "$3" in
    */*|*..*) exit 2 ;;
  esac
  [[ "$3" =~ ^mtproxyl-[0-9]{8}-[0-9]{6}\.tar\.gz$ ]] || exit 2
  f="` + cfg.BackupDir() + `/$3"
  [ -f "$f" ] || exit 3
  exec cat "$f"
fi
exit 1
`
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}
	cfg.ScriptPath = script
	return cfg
}

// mustWriteBackup creates a backup file with the given contents.
func mustWriteBackup(t *testing.T, dir, name, content string) {
	t.Helper()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatalf("mkdir %s: %v", dir, err)
	}
	if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0o600); err != nil {
		t.Fatalf("write backup: %v", err)
	}
}

func TestPhase2RoutesRequireAuth(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})
	for _, target := range []string{
		"/api/mtproxyl/nft",
		"/api/mtproxyl/geoblock",
		"/api/mtproxyl/upstreams",
		"/api/mtproxyl/upstreams/overlay",
		"/api/mtproxyl/mtdd/suspects",
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, target, nil))
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("%s without auth: got %d, want 401", target, rec.Code)
		}
	}
}

func TestNftParamRejectsInjectionOverHTTP(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})
	for _, body := range []string{
		`{"key":"NFT_IOS_RATE","value":"1/second; id"}`,
		`{"key":"NFT_IOS_RATE; id","value":"1/second"}`,
		`{"key":"NFT_IOS_RATE","value":"--flag"}`,
		`{"key":"","value":"x"}`,
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/nft/params", body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("params %s: got %d, want 400", body, rec.Code)
		}
	}
}

func TestNftActionRejectsUnlisted(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})
	for _, body := range []string{
		`{"action":"set"}`,
		`{"action":"apply; id"}`,
		`{"action":""}`,
		`{"action":"status"}`,
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/nft/action", body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("action %s: got %d, want 400", body, rec.Code)
		}
	}
}

func TestGeoblockRejectsBadCountry(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/geoblock", `{"country":"us; id"}`))
	if rec.Code != http.StatusBadRequest {
		t.Errorf("add: got %d, want 400", rec.Code)
	}
	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodPut, "/api/mtproxyl/geoblock/mode", `{"mode":"whitelist; id"}`))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("geoblock mode injection status = %d, want 400", rec.Code)
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodDelete,
		"/api/mtproxyl/geoblock/"+url.PathEscape("../../etc"), ""))
	if rec.Code != http.StatusBadRequest {
		t.Errorf("delete: got %d, want 400", rec.Code)
	}
}

func TestUpstreamOnlyPassesFieldsForSelectedType(t *testing.T) {
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\nprintf '%s|' \"$@\"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	for _, tc := range []struct{ body, want string }{
		{`{"type":"direct","name":"wan","address":"example.org:1080","user":"old","password":"old!","weight":10,"iface":"eth1","scopes":"me,fetch"}`, "wan|direct||||10|eth1|me,fetch|"},
		{`{"type":"direct","name":"wan","user":"old","password":"valid"}`, "wan|direct||||0|||"},
		{`{"type":"socks4","name":"s4","address":"example.org:1080","user":"id","password":"old!"}`, "s4|socks4|example.org:1080|id||0|||"},
		{`{"type":"shadowsocks","name":"ss","address":"ss://method:key@example.org:8388","user":"old","password":"old!"}`, "ss|shadowsocks|ss://method:key@example.org:8388|||0|||"},
		{`{"type":"socks5","name":"s5","address":"example.org:1080","user":"login","password":"valid"}`, "s5|socks5|example.org:1080|login|valid|0|||"},
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/upstreams", tc.body))
		if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "upstream|add|"+tc.want) {
			t.Errorf("want %s, got %d: %s", tc.want, rec.Code, rec.Body.String())
		}
	}
}

func TestUpstreamErrorOmitsCredentials(t *testing.T) {
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\necho 'restart failed' >&2\nexit 1\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/upstreams",
		`{"name":"wan","type":"socks5","address":"example.org:1080","user":"login","password":"private-value"}`))
	if rec.Code < 400 || strings.Contains(rec.Body.String(), "private-value") || !strings.Contains(rec.Body.String(), "restart failed") {
		t.Fatalf("unexpected error: %d %s", rec.Code, rec.Body.String())
	}
}

func TestUpstreamRejectsBadSpec(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})
	for _, body := range []string{
		`{"name":"a; id","type":"direct"}`,
		`{"name":"x","type":"http"}`,
		`{"name":"x","type":"socks5","address":"1.2.3.4:1080; id"}`,
		`{"name":"x","type":"socks5"}`,
		`{"name":"x","type":"socks5","address":"example.org:1080","password":"bad!"}`,
		`{"name":"x","type":"direct","iface":"bad!"}`,
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/upstreams", body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("upstream %s: got %d, want 400", body, rec.Code)
		}
	}

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, authedRequest(t, http.MethodDelete,
		"/api/mtproxyl/upstreams/"+url.PathEscape("../etc"), ""))
	if rec.Code != http.StatusBadRequest {
		t.Errorf("delete: got %d, want 400", rec.Code)
	}
}

func TestSelfmaskParamRejectsInjection(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})
	for _, body := range []string{
		`{"key":"SELFMASK_DOMAIN","value":"a; id"}`,
		`{"key":"SELFMASK_DOMAIN; id","value":"a"}`,
		`{"key":"NFT_IOS_RATE","value":"1/second"}`,
		`{"key":"SELFMASK_DOMAIN","value":"--flag"}`,
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/selfmask/params", body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("params %s: got %d, want 400", body, rec.Code)
		}
	}
}

func TestMtddSuspectsAndDevicesRejectBadInput(t *testing.T) {
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, InstallDir: t.TempDir()})
	for _, c := range []struct{ path, body string }{
		{"/api/mtproxyl/mtdd/suspects", `{"action":"rm -rf"}`},
		{"/api/mtproxyl/mtdd/suspects", `{"action":"block","score":0}`},
		{"/api/mtproxyl/mtdd/suspects", `{"action":"block","score":101}`},
		{"/api/mtproxyl/mtdd/suspects", `{"action":"ban","score":-1}`},
		{"/api/mtproxyl/mtdd/suspects", `not json`},
		{"/api/mtproxyl/users/alice/devices", `{"max_devices":-1}`},
		{"/api/mtproxyl/users/alice/devices", `{"max_devices":1000001}`},
		{"/api/mtproxyl/users/" + url.PathEscape("a;b") + "/devices", `{"max_devices":1}`},
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, c.path, c.body))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("%s %s: got %d, want 400", c.path, c.body, rec.Code)
		}
	}
	for _, path := range []string{"/api/mtproxyl/mtdd/suspects", "/api/mtproxyl/users/alice/devices"} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, path, strings.NewReader(`{}`)))
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("%s without auth: got %d, want 401", path, rec.Code)
		}
	}
}

func TestVlessConfig(t *testing.T) {
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	code := `#!/bin/sh
[ "$1 $2" = "vless config" ] && [ "$#" = 3 ] || exit 1
case "$3" in
show) echo '{"revision":"one","config":{"outbounds":[]}}' ;;
check) grep -q sendThrough || exit 1; echo '{"checked":true}' ;;
write) read -r data || true
       if [ "$data" = '{}' ]; then echo stale >&2; exit 3; fi
       echo "$data" ;;
*) exit 1 ;;
esac
`
	if err := os.WriteFile(script, []byte(code), 0700); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	const path = "/api/mtproxyl/vless/config"
	const payload = `{"revision":"one","config":{"outbounds":[{"tag":"vless-out","sendThrough":"192.0.2.1"}]}}`
	for _, tc := range []struct {
		method, suffix, body, want string
		status                     int
	}{
		{"GET", "", "", "revision", 200},
		{"POST", "/check", payload, "checked", 200},
		{"PUT", "", payload, "192.0.2.1", 200},
		{"PUT", "", "{}", "config_changed", 409},
		{"PUT", "", "{", "invalid_request", 400},
		{"PUT", "", strings.Repeat("x", 1<<20+1), "invalid_request", 413},
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, tc.method, path+tc.suffix, tc.body))
		if rec.Code != tc.status || rec.Header().Get("Cache-Control") != "no-store" || !strings.Contains(rec.Body.String(), tc.want) {
			t.Errorf("%s%s: %d %s", tc.method, tc.suffix, rec.Code, rec.Body.String())
		}
		rec = httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(tc.method, path+tc.suffix, nil))
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("missing auth: %d", rec.Code)
		}
	}
}

func TestVlessDantePort(t *testing.T) {
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\necho \"$@\"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	for body, arg := range map[string]string{
		`{"port":1080}`: "1080", `{"port":0}`: "off", `{"port":65535}`: "65535",
		`{}`: "", `{"port":null}`: "", `{"port":65536}`: "", `{"port":-1}`: "", `{"port":"off"}`: "",
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodPost, "/api/mtproxyl/vless/dante", body))
		if arg == "" {
			if rec.Code != http.StatusBadRequest {
				t.Errorf("accepted %s: %d", body, rec.Code)
			}
		} else if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "vless dante "+arg) {
			t.Errorf("%s: %d: %s", body, rec.Code, rec.Body.String())
		}
	}
}

func TestActionsAcknowledgeBeforeApplying(t *testing.T) {
	for _, tc := range []struct{ method, path, body, operation, command string }{
		{"POST", "vless/on", "", "vless:on", "on"},
		{"POST", "vless/off", "", "vless:off", "off"},
		{"POST", "vless/recover", "", "vless:recover", "recover"},
		{"POST", "upstreams?async=1", `{"name":"wan","type":"direct"}`, "upstream:add", "add"},
		{"DELETE", "upstreams/wan?async=1", "", "upstream:remove", "remove"},
		{"POST", "upstreams/wan/toggle?async=1", `{"enabled":true}`, "upstream:toggle", "enable"},
	} {
		t.Run(tc.operation, func(t *testing.T) {
			dir := t.TempDir()
			script := filepath.Join(dir, "mtproxyl")
			gate := filepath.Join(dir, "continue")
			done := filepath.Join(dir, "done")
			code := "#!/bin/sh\nfor _ in $(seq 200); do\n" +
				"  if [ -f " + gate + " ]; then printf '%s' \"$2\" > " + done + "; exit 0; fi\n" +
				"  sleep .02\ndone\nexit 1\n"
			if err := os.WriteFile(script, []byte(code), 0700); err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { _ = os.WriteFile(gate, nil, 0600) })
			mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
			rec := httptest.NewRecorder()
			mux.ServeHTTP(rec, authedRequest(t, tc.method, "/api/mtproxyl/"+tc.path, tc.body))
			var result struct {
				Data struct{ Name, Phase string }
			}
			if rec.Code != http.StatusAccepted || !rec.Flushed ||
				json.Unmarshal(rec.Body.Bytes(), &result) != nil ||
				result.Data.Name != tc.operation || result.Data.Phase != "running" {
				t.Fatalf("response before apply: %d %s", rec.Code, rec.Body.String())
			}
			if err := os.WriteFile(gate, nil, 0600); err != nil {
				t.Fatal(err)
			}
			for deadline := time.Now().Add(time.Second); time.Now().Before(deadline); time.Sleep(10 * time.Millisecond) {
				if data, _ := os.ReadFile(done); string(data) == tc.command {
					return
				}
			}
			t.Fatal("operation did not continue after the response")
		})
	}
}

func TestDoctorOnDemand(t *testing.T) {
	script := filepath.Join(t.TempDir(), "mtproxyl.sh")
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	for _, tt := range []struct {
		body   string
		status int
	}{
		{`echo '{"version":"1.8.33","checked_at":"2026-12-21T00:00:00Z","checks":[{"status":"error","title":"Диск","detail":"0%","group":"Система","extra":"private"}]}'`, 200},
		{`echo '{"checks":[]}'`, 502},
		{`echo private; exit 1`, 502},
	} {
		if err := os.WriteFile(script, []byte("#!/bin/sh\n[ \"$*\" = 'doctor --json' ] || exit 1\n"+tt.body+"\n"), 0755); err != nil {
			t.Fatal(err)
		}
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, http.MethodGet, "/api/mtproxyl/doctor", ""))
		if rec.Code != tt.status || rec.Header().Get("Cache-Control") != "no-store" || strings.Contains(rec.Body.String(), "private") {
			t.Fatalf("doctor %d %s", rec.Code, rec.Body.String())
		}
	}
}

func TestChanges(t *testing.T) {
	path := filepath.Join(t.TempDir(), "cli")
	const script = `#!/bin/sh
case "$*" in
    "changes --json") echo '{"events":[],"pending":null}' ;;
    "changes confirm 123456789012345678901234") exit 0 ;;
    "panel path /new --guard") exit 0 ;;
    *) exit 1 ;;
esac
`
	if err := os.WriteFile(path, []byte(script), 0755); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: path})
	for _, tc := range []struct {
		method, path, body string
		status             int
	}{
		{"GET", "changes", "", 200},
		{"POST", "changes", `{"action":"expire","id":"123456789012345678901234"}`, 400},
		{"POST", "changes", `{"action":"undo","id":"wrong"}`, 400},
		{"POST", "changes", `{"action":"confirm","id":"123456789012345678901234"}`, 200},
		{"POST", "panel-access", `{"action":"path","base_path":"/new","guarded":true}`, 200},
	} {
		w := httptest.NewRecorder()
		mux.ServeHTTP(w, authedRequest(t, tc.method, "/api/mtproxyl/"+tc.path, tc.body))
		if w.Code != tc.status {
			t.Errorf("%v got %v %s", tc, w.Code, w.Body.String())
		}
	}
}

func TestProtectedBackupRequests(t *testing.T) {
	script := filepath.Join(t.TempDir(), "cli")
	body := `#!/bin/bash
case "$*" in
  "doctor --backup mtproxyl-20261221-101010.tar.gz.enc")
    IFS= read -r pw && [ "$pw" = 'sample password' ] || exit 1
    echo '{"files":2,"users":1,"changes":[],"parts":["users"],"members":["secrets.conf"]}' ;;
  "backup encrypt --stdin")
    IFS= read -r pw && IFS= read -r repeat && [ "$pw" = "$repeat" ] || exit 1
    echo "mtproxyl-20261221-101010.tar.gz.enc" ;;
  *) exit 2 ;;
esac
`
	if err := os.WriteFile(script, []byte(body), 0700); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	const prefix = "/api/mtproxyl/backups"
	const verify = prefix + "/mtproxyl-20261221-101010.tar.gz.enc/verify"
	for _, tc := range []struct {
		path, body string
		code       int
	}{
		{prefix, `{"password":"sample password"}`, 200},
		{verify, `{"password":"sample password"}`, 200},
		{verify, `{"password":"wrong password"}`, 502},
		{prefix + "/restore", `{"name":"mtproxyl-20261221-101010.tar.gz.enc","part":"users"}`, 400},
		{prefix + "/restore", `{"name":"mtproxyl-20261221-101010.tar.gz","part":"../../etc"}`, 400},
	} {
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, "POST", tc.path, tc.body))
		if rec.Code != tc.code || strings.Contains(rec.Body.String(), "password") {
			t.Fatalf("%s: %d %s", tc.path, rec.Code, rec.Body)
		}
	}
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("POST", verify, nil))
	if rec.Code != 401 {
		t.Fatalf("anonymous verify: %d", rec.Code)
	}
}

func TestInstallBuilder(t *testing.T) {
	const path = "/api/mtproxyl/builder"
	script := filepath.Join(t.TempDir(), "cli")
	if err := os.WriteFile(script, []byte(`#!/bin/sh
[ "$#" = 2 ] && [ "$1" = builder ] && [ "$2" = --json ] || exit 1
read -r body
case "$body" in
  '{"engine":"mtdd"}') echo '{"command":"example","notes":[]}' ;;
  '{"port":"0"}') echo 'Неверный порт' >&2; exit 2 ;;
  *) exit 1 ;;
esac
`), 0700); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: script})
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("POST", path, nil))
	if rec.Code != 401 {
		t.Fatalf("unauthorized: %d", rec.Code)
	}
	for _, tc := range []struct {
		body  string
		code  int
		match string
	}{
		{`{"engine":"mtdd"}`, 200, `"command":"example"`},
		{`{"port":"0"}`, 400, "Неверный порт"},
		{`{} {}`, 400, "invalid_request"},
		{`{"port":1}`, 400, "invalid_request"},
		{strings.Repeat(" ", 8192) + "{}", 400, "invalid_request"},
		{`null`, 400, "invalid_request"},
	} {
		rec = httptest.NewRecorder()
		mux.ServeHTTP(rec, authedRequest(t, "POST", path, tc.body))
		if rec.Code != tc.code || !strings.Contains(rec.Body.String(), tc.match) || rec.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("expected %d %q, got %d %s", tc.code, tc.match, rec.Code, rec.Body.String())
		}
	}
}
