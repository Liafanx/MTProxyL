package mtproxylctl

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func TestEngineCleanupPreviewAndApply(t *testing.T) {
	dir := t.TempDir()
	script := filepath.Join(dir, "cli")
	body := `#!/bin/sh
case "$*" in
  'engine cleanup --json') echo '{"candidates":[{"reference":"mtproxyl-telemt:3.5.4","id":"sha256:unused","size":"17MB"}]}' ;;
  'engine cleanup --yes') echo 'removed' ;;
  *) exit 9 ;;
esac
`
	if err := os.WriteFile(script, []byte(body), 0700); err != nil {
		t.Fatal(err)
	}
	c := New(config.MtproxylConfig{Enabled: true, ScriptPath: script})
	p, err := c.EngineCleanupPreview(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(p.Candidates) != 1 || p.Candidates[0].Reference != "mtproxyl-telemt:3.5.4" {
		t.Fatalf("preview: %+v", p)
	}
	out, err := c.EngineCleanup(context.Background())
	if err != nil || strings.TrimSpace(out) != "removed" {
		t.Fatalf("apply: %q %v", out, err)
	}
}

func TestValidateEngineTag(t *testing.T) {
	good := []string{"v3.4.25", "3.4.25", "v3.4.25-rc1", "latest"}
	for _, tag := range good {
		if err := ValidateEngineTag(tag); err != nil {
			t.Errorf("ValidateEngineTag(%q) = %v, ожидался nil", tag, err)
		}
	}
	bad := []string{
		"",
		"   ",
		"-3.4.25",
		"v3.4.25; rm -rf /",
		"../../etc/passwd",
		"v3.4.25 extra",
		"v" + strings.Repeat("9", 64),
	}
	for _, tag := range bad {
		if err := ValidateEngineTag(tag); err == nil {
			t.Errorf("ValidateEngineTag(%q) прошёл, ожидалась ошибка", tag)
		}
	}
}

func TestEngineKindPreviewAndConfirmedSwitch(t *testing.T) {
	script := filepath.Join(t.TempDir(), "cli")
	body := `#!/bin/sh
case "$*" in
 'engine kind mtdd --plan') echo '{"from":"telemt","to":"mtdd","blockers":[],"changes":["carrier: websocket"]}' ;;
 'engine kind mtdd --yes'|'engine kind mtdd --mtdd-channel main --yes'|'engine kind mtdd --mtdd-channel dev --yes'|'engine kind mtdd --mtdd-channel 1.0.3 --yes') echo changed ;;
 'web tls /etc/mtdd/cert.pem /etc/mtdd/key.pem') echo tls ;;
 'web tls off') echo frontend ;;
 *) exit 9 ;;
esac
`
	if err := os.WriteFile(script, []byte(body), 0700); err != nil {
		t.Fatal(err)
	}
	c := New(config.MtproxylConfig{Enabled: true, ScriptPath: script})
	plan, err := c.EngineKindPlan(context.Background(), "mtdd")
	if err != nil || plan.To != "mtdd" || len(plan.Changes) != 1 {
		t.Fatalf("preview: %+v %v", plan, err)
	}
	for _, channel := range []string{"", "main", "dev", "1.0.3"} {
		if _, err := c.EngineKindSwitch(context.Background(), "mtdd", channel); err != nil {
			t.Fatal(err)
		}
	}
	for _, pair := range [][2]string{{"--yes", ""}, {"telemt", "main"}, {"mtdd", "--yes"}, {"mtdd", "dev --plan"}, {"mtdd", "1.2"}} {
		if ValidEngineSwitch(pair[0], pair[1]) {
			t.Fatalf("invalid choice accepted: %v", pair)
		}
	}
	if _, err := c.WebTLS(context.Background(), "/etc/mtdd/cert.pem", "/etc/mtdd/key.pem", false); err != nil {
		t.Fatal(err)
	}
	if _, err := c.WebTLS(context.Background(), "", "", true); err != nil {
		t.Fatal(err)
	}
	if _, err := c.WebTLS(context.Background(), "relative", "/etc/mtdd/key.pem", false); err == nil {
		t.Fatal("relative PEM path accepted")
	}
}
