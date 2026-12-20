package telemt_config

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/pelletier/go-toml/v2"
)

// SaveConfigFile writes Telemt's config directly (file edit mode), preserving
// inode/owner/mode and falling back to `sudo tee` without write permission.
// Backups go to backupDir so this never needs access to Telemt's directory.
func SaveConfigFile(configPath, content, backupDir string) error {
	_, err := SaveConfigRevision(configPath, content, backupDir, "")
	return err
}

var ErrRevisionConflict = errors.New("config revision changed")

// SaveConfigRevision compares the version being backed up and returns the hash after normalization.
func SaveConfigRevision(configPath, content, backupDir, expected string) (string, error) {
	if strings.Contains(configPath, "..") {
		return "", fmt.Errorf("invalid config path")
	}

	var testMap map[string]interface{}
	if err := toml.Unmarshal([]byte(content), &testMap); err != nil {
		return "", fmt.Errorf("invalid TOML syntax: %w", err)
	}
	content = removeIntegerUnderscores(content)
	content = inlineTablesToSections(content)

	if err := backupToDir(configPath, backupDir, expected); err != nil {
		return "", fmt.Errorf("create backup: %w", err)
	}

	err := writeConfigInPlace(configPath, content)
	if errors.Is(err, os.ErrPermission) {
		err = writeViaSudoTee(configPath, content)
	}
	if err != nil {
		return "", fmt.Errorf("write config: %w", err)
	}

	now := time.Now()
	_ = os.Chtimes(configPath, now, now)
	return Hash(content), nil
}

func backupToDir(src, backupDir, expected string) error {
	data, err := os.ReadFile(src)
	if err != nil {
		if os.IsNotExist(err) {
			if expected != "" {
				return ErrRevisionConflict
			}
			return nil
		}
		return err
	}
	if expected != "" && calculateHash(data) != expected {
		return ErrRevisionConflict
	}
	if err := os.MkdirAll(backupDir, 0o700); err != nil {
		return err
	}
	name := fmt.Sprintf("%s.backup.%s", filepath.Base(src), time.Now().Format("20060102-150405.000000000"))
	return os.WriteFile(filepath.Join(backupDir, name), data, 0o600)
}

// writeViaSudoTee pipes content to `sudo tee <path>` (stdout discarded). The
// matching NOPASSWD sudoers line is installed by install.sh for file mode.
func writeViaSudoTee(configPath, content string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "sudo", "-n", "tee", configPath)
	cmd.WaitDelay = 2 * time.Second
	cmd.Stdin = strings.NewReader(content)
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("sudo tee failed: %w", err)
	}
	return nil
}
