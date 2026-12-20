package server

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
	"github.com/Liafanx/mtproxyl-panel/internal/telemt_config"
)

func editFixture(t *testing.T) (*http.ServeMux, string, string) {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, "test.toml")
	const initial = "[server]\nport = 443\n"
	if err := os.WriteFile(path, []byte(initial), 0600); err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	srv := New(&config.Config{DataDir: dir, Telemt: config.TelemtConfig{ConfigEditMode: "file", ConfigPath: path}})
	srv.registerConfigRoutes(mux, testJWTSecret, nil)
	return mux, path, telemt_config.Hash(initial)
}

func saveRequest(t *testing.T, hash, content string) *http.Request {
	t.Helper()
	payload, err := json.Marshal(map[string]string{"content": content, "hash": hash})
	if err != nil {
		t.Fatal(err)
	}
	return authedRequest(t, "POST", "/api/telemt/config/save", string(payload))
}

func TestConfigExternalRevision(t *testing.T) {
	mux, path, hash := editFixture(t)
	const other = "[server]\nport = 7443\n"
	if err := os.WriteFile(path, []byte(other), 0600); err != nil {
		t.Fatal(err)
	}
	rr := httptest.NewRecorder()
	mux.ServeHTTP(rr, saveRequest(t, hash, "[server]\nport = 8443\n"))
	body, err := os.ReadFile(path)
	if err != nil || string(body) != other || rr.Code != 409 {
		t.Fatalf("external modification overwritten, HTTP %d: %v", rr.Code, err)
	}
}

func TestConfigConcurrentRevisions(t *testing.T) {
	mux, _, hash := editFixture(t)
	start := make(chan struct{})
	result := make(chan int, 2)
	for i := 0; i < 2; i++ {
		req := saveRequest(t, hash, fmt.Sprintf("[server]\nport = %d\n", 8443+i))
		go func() {
			<-start
			rr := httptest.NewRecorder()
			mux.ServeHTTP(rr, req)
			result <- rr.Code
		}()
	}
	close(start)
	codes := []int{<-result, <-result}
	sort.Ints(codes)
	if codes[0] != 200 || codes[1] != 409 {
		t.Fatalf("two editors, HTTP %v", codes)
	}
}

func TestConfigRevisionMatchesDisk(t *testing.T) {
	mux, path, hash := editFixture(t)
	for _, input := range []string{"[server]\nport = 8_443\n", "[server]\nport = 8444\n"} {
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, saveRequest(t, hash, input))
		var res struct {
			Data struct {
				Hash string `json:"new_hash"`
			} `json:"data"`
		}
		if err := json.Unmarshal(rr.Body.Bytes(), &res); err != nil || rr.Code != 200 {
			t.Fatalf("HTTP %d: %v", rr.Code, err)
		}
		_, onDisk, err := telemt_config.ReadConfig(path)
		if err != nil || onDisk != res.Data.Hash {
			t.Fatalf("revision differs after normalization: %v", err)
		}
		hash = res.Data.Hash
	}
	// Старые клиенты не присылают хеш.
	rr := httptest.NewRecorder()
	mux.ServeHTTP(rr, saveRequest(t, "", "[server]\nport = 8445\n"))
	if rr.Code != 200 {
		t.Fatalf("legacy HTTP %d", rr.Code)
	}
}

func TestConfigWrongTarget(t *testing.T) {
	for _, mode := range []string{"exit 1", "echo '{\"mode\":\"manager\",\"engine_kind\":\"mtdd\"}'", "echo '{\"mode\":\"reanimator\",\"tools_only\":true}'"} {
		dir := t.TempDir()
		cmd := filepath.Join(dir, "mtproxyl.sh")
		path := filepath.Join(dir, "test.toml")
		const initial = "[server]\nport = 443\n"
		if err := os.WriteFile(path, []byte(initial), 0600); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(cmd, []byte("#!/bin/sh\n"+mode+"\n"), 0700); err != nil {
			t.Fatal(err)
		}
		cfg := config.Config{DataDir: dir, Telemt: config.TelemtConfig{ConfigEditMode: "file", ConfigPath: path}, Mtproxyl: config.MtproxylConfig{Enabled: true, ScriptPath: cmd, InstallDir: dir}}
		mux := http.NewServeMux()
		New(&cfg).registerConfigRoutes(mux, testJWTSecret, nil)
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, saveRequest(t, telemt_config.Hash(initial), "[server]\nport = 8443\n"))
		body, err := os.ReadFile(path)
		if err != nil || string(body) != initial || rr.Code < 400 {
			t.Errorf("wrong target %s, HTTP %d: %v", mode, rr.Code, err)
		}
	}
}

func TestConfigReanimatorRevision(t *testing.T) {
	dir := t.TempDir()
	cmd := filepath.Join(dir, "mtproxyl.sh")
	path := filepath.Join(dir, "test.toml")
	const initial = "[server]\nport = 443\n"
	if err := os.WriteFile(path, []byte(initial), 0600); err != nil {
		t.Fatal(err)
	}
	script := `#!/bin/sh
cd "$(dirname "$0")" || exit 1
case "$*" in
 "mode --json") echo '{"mode":"reanimator","engine_config":"test.toml"}';;
 "target-config show") cat test.toml;;
 "target-config write") printf '%s\n' "$(cat)" >test.toml;;
 *) exit 2;;
esac
`
	if err := os.WriteFile(cmd, []byte(script), 0700); err != nil {
		t.Fatal(err)
	}
	cfg := config.Config{DataDir: dir, Mtproxyl: config.MtproxylConfig{Enabled: true, ScriptPath: cmd, InstallDir: dir}}
	mux := http.NewServeMux()
	New(&cfg).registerConfigRoutes(mux, testJWTSecret, nil)
	hash := telemt_config.Hash(initial)
	for _, expected := range []int{200, 409} {
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, saveRequest(t, hash, "[server]\nport = 8443"))
		if rr.Code != expected {
			t.Errorf("want %d, HTTP %d", expected, rr.Code)
		}
		_, current, err := telemt_config.ReadConfig(path)
		if err != nil || (expected == 200 && !strings.Contains(rr.Body.String(), current)) {
			t.Errorf("reanimator revision differs: %v", err)
		}
	}
}
