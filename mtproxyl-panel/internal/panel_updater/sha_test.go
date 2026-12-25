package panel_updater

import (
	"os"
	"path/filepath"
	"testing"
)

func TestVerifySha256EmptyDoesNotPanic(t *testing.T) {
	p := filepath.Join(t.TempDir(), "bin")
	_ = os.WriteFile(p, []byte("hello"), 0o600)
	if err := VerifySha256(p, ""); err == nil {
		t.Fatal("expected error for empty sha256 line")
	}
	if err := VerifySha256(p, "   \n\t "); err == nil {
		t.Fatal("expected error for whitespace sha256 line")
	}
}
