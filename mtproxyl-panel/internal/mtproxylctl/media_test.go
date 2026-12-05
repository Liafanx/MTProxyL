package mtproxylctl

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func TestMediaLimitsShapingConfig(t *testing.T) {
	dir := t.TempDir()
	logFile := filepath.Join(dir, "calls.log")
	script := filepath.Join(dir, "mtproxyl.sh")
	body := `#!/bin/bash
printf '%s\n' "$*" >> ` + logFile + `
if [ "$1" = media ] && [ "$2" = status ] && [ "$3" = --json ]; then
  printf '{"available":true,"user_kbps":20000,"total_kbps":500000,"download":{"user_kbps":20000,"total_kbps":500000,"burst_kib":512,"dcs":[-2,-4]},"upload":{"user_kbps":10000,"total_kbps":250000,"burst_kib":256,"dcs":[-1]}}\n'
  exit 0
fi
echo "OK $*"
`
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}

	c := New(config.MtproxylConfig{Enabled: true, ScriptPath: script, UseSudo: false})
	ctx := context.Background()

	got, err := c.GetMediaLimits(ctx)
	if err != nil {
		t.Fatalf("GetMediaLimits: %v", err)
	}
	if !got.Available || got.Download.UserKbps != 20000 || got.Download.BurstKib != 512 || len(got.Download.DCs) != 2 || got.Upload.UserKbps != 10000 {
		t.Fatalf("unexpected media status: %+v", got)
	}

	// Validation errors
	if _, err := c.SetMediaLimitsConfig(ctx, MediaLimitsInput{
		Download: &MediaDirectionInput{BurstKib: 8},
	}); err == nil {
		t.Error("burst 8 should fail")
	}
	if _, err := c.SetMediaLimitsConfig(ctx, MediaLimitsInput{
		Upload: &MediaDirectionInput{DCs: []int{2}},
	}); err == nil {
		t.Error("positive DC should fail")
	}
	if _, err := c.SetMediaLimitsConfig(ctx, MediaLimitsInput{
		Upload: &MediaDirectionInput{DCs: []int{-2, -2}},
	}); err == nil {
		t.Error("duplicate DC should fail")
	}

	// Full download + upload config
	if _, err := c.SetMediaLimitsConfig(ctx, MediaLimitsInput{
		Download: &MediaDirectionInput{UserMbps: 20.5, TotalMbps: 500, BurstKib: 512, DCs: []int{-2, -4}},
		Upload:   &MediaDirectionInput{UserMbps: 10, TotalMbps: 250, BurstKib: 0, DCs: nil},
	}); err != nil {
		t.Fatalf("SetMediaLimitsConfig full: %v", err)
	}

	// Clear
	if _, err := c.SetMediaLimitsConfig(ctx, MediaLimitsInput{Clear: true}); err != nil {
		t.Fatalf("SetMediaLimitsConfig clear: %v", err)
	}

	raw, err := os.ReadFile(logFile)
	if err != nil {
		t.Fatal(err)
	}
	text := string(raw)
	for _, want := range []string{
		"media set --user 20.5 --total 500 --burst 512 --dcs -2,-4 --upload-user 10 --upload-total 250 --upload-burst 0 --upload-dcs all",
		"media off",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("expected %q in log:\n%s", want, text)
		}
	}
}
