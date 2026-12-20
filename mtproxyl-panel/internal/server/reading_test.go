package server

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func TestPanelReadsAreLocal(t *testing.T) {
	panel := func(engine string) *http.ServeMux {
		dir := t.TempDir()
		cmd := filepath.Join(dir, "mtproxyl.sh")
		body := "#!/bin/sh\ncd \"$(dirname \"$0\")\" || exit 1\ncat settings.conf\n"
		if err := os.WriteFile(cmd, []byte(body), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(dir+"/settings.conf", []byte(engine), 0600); err != nil {
			t.Fatal(err)
		}
		return newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: cmd, InstallDir: dir})
	}
	for _, engine := range []string{"telemt", "mtdd", "telemt"} {
		mux := panel(`{"mode":"manager","engine_kind":"` + engine + `"}`)
		for _, url := range []string{"status", "mode"} {
			rr := httptest.NewRecorder()
			mux.ServeHTTP(rr, authedRequest(t, "GET", "/api/mtproxyl/"+url, ""))
			if rr.Code != 200 || !strings.Contains(rr.Body.String(), `"engine_kind":"`+engine+`"`) {
				t.Errorf("want %s, got %s", engine, rr.Body.String())
			}
		}
	}
}

func TestPanelModeDetailsOptIn(t *testing.T) {
	dir := t.TempDir()
	cmd := filepath.Join(dir, "mtproxyl.sh")
	body := `#!/bin/sh
cd "$(dirname "$0")" || exit 1
echo "$1" >> calls
echo '{"mode":"reanimator","engine_kind":"telemt","tools_only":true,"port":7443}'
`
	if err := os.WriteFile(cmd, []byte(body), 0700); err != nil {
		t.Fatal(err)
	}
	mux := newMtproxylMux(t, config.MtproxylConfig{Enabled: true, ScriptPath: cmd, InstallDir: dir})
	for _, path := range []string{"status", "status?include=mode", "mode"} {
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, authedRequest(t, "GET", "/api/mtproxyl/"+path, ""))
		text := rr.Body.String()
		details := strings.Contains(text, `"mode_status":`)
		if rr.Code != 200 || details != (path == "status?include=mode") || !strings.Contains(text, `"tools_only":true`) || strings.Contains(text, `"port":7443`) != (path != "status") {
			t.Errorf("%s: %s", path, text)
		}
	}
	if log, err := os.ReadFile(dir + "/calls"); err != nil || string(log) != "mode\n" {
		t.Errorf("mode calls: %q, %v", log, err)
	}
}
