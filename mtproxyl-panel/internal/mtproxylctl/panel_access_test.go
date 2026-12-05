package mtproxylctl

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func TestPanelAccessRoundTripAndValidation(t *testing.T) {
	dir := t.TempDir()
	logFile := filepath.Join(dir, "calls.log")
	script := filepath.Join(dir, "mtproxyl.sh")
	body := `#!/bin/bash
printf '%s\n' "$*" >> ` + logFile + `
if [ "$1" = panel ] && [ "$2" = access ] && [ "$3" = --json ]; then
  printf '{"installed":true,"listen":"0.0.0.0:8080","port":8080,"base_path":"/panel","username":"admin","selfmask_enabled":false}\n'
  exit 0
fi
if [ "$1" = panel ] && [ "$2" = password ] && [ "$3" = --stdin ]; then
  IFS= read -r pw
  printf 'PW:%s\n' "$pw" >> ` + logFile + `
  echo "OK password"
  exit 0
fi
echo "OK $*"
`
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}

	c := New(config.MtproxylConfig{Enabled: true, ScriptPath: script, UseSudo: false})
	ctx := context.Background()

	info, err := c.PanelAccess(ctx)
	if err != nil {
		t.Fatalf("PanelAccess: %v", err)
	}
	if !info.Installed || info.Port != 8080 || info.BasePath != "/panel" || info.Username != "admin" {
		t.Fatalf("unexpected PanelAccess: %+v", info)
	}

	if _, err := c.SetPanelPort(ctx, 0); err == nil {
		t.Error("port 0 should fail")
	}
	if _, err := c.SetPanelPort(ctx, 70000); err == nil {
		t.Error("port 70000 should fail")
	}
	if _, err := c.SetPanelPort(ctx, 8443); err != nil {
		t.Fatalf("SetPanelPort(8443): %v", err)
	}

	if _, err := c.SetPanelPath(ctx, "../etc"); err == nil {
		t.Error("path traversal should fail")
	}
	if _, err := c.SetPanelPath(ctx, "panel/"); err != nil {
		t.Fatalf("SetPanelPath(panel/): %v", err)
	}
	if _, err := c.SetPanelPath(ctx, "/"); err != nil {
		t.Fatalf("SetPanelPath(/): %v", err)
	}

	if _, err := c.SetPanelUser(ctx, "bad user"); err == nil {
		t.Error("username with space should fail")
	}
	if _, err := c.SetPanelUser(ctx, "ops_admin"); err != nil {
		t.Fatalf("SetPanelUser: %v", err)
	}

	if _, err := c.SetPanelPassword(ctx, "12345"); err == nil {
		t.Error("short password should fail")
	}
	if _, err := c.SetPanelPassword(ctx, "bad\npass"); err == nil {
		t.Error("password with newline should fail")
	}
	if _, err := c.SetPanelPassword(ctx, "secret-pass-42"); err != nil {
		t.Fatalf("SetPanelPassword: %v", err)
	}

	raw, err := os.ReadFile(logFile)
	if err != nil {
		t.Fatal(err)
	}
	got := string(raw)
	for _, want := range []string{
		"panel port 8443 --defer-restart",
		"panel path /panel --defer-restart",
		"panel path - --defer-restart",
		"panel user ops_admin --defer-restart",
		"panel password --stdin --defer-restart",
		"PW:secret-pass-42",
	} {
		if !strings.Contains(got, want) {
			t.Errorf("expected %q in log:\n%s", want, got)
		}
	}
}
