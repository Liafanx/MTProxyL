package mtproxylctl

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
)

// Backup is one entry of `mtproxyl backup list --json`.
type Backup struct {
	Name  string `json:"name"`
	Size  int64  `json:"size"`
	Mtime int64  `json:"mtime"`
}

// backupNameRe matches exactly what create_backup produces:
// mtproxyl-YYYYMMDD-HHMMSS.tar.gz. The name goes into a sudo-invoked command,
// so it is validated, not cleaned: anchoring rejects separators, ".." and
// shell metacharacters outright.
var backupNameRe = regexp.MustCompile(`^mtproxyl-\d{8}-\d{6}\.tar\.gz(\.enc)?$`)

// ErrInvalidBackupName marks a rejected archive name, so handlers can answer
// 400 rather than reporting it as a CLI failure.
var ErrInvalidBackupName = errors.New("invalid backup name")

// ErrBackupNotFound lets handlers answer 404 for a missing archive.
var ErrBackupNotFound = errors.New("backup not found")

// ValidateBackupName reports whether name is a well-formed backup archive name.
func ValidateBackupName(name string) error {
	if !backupNameRe.MatchString(name) {
		return fmt.Errorf("%w: %q", ErrInvalidBackupName, name)
	}
	return nil
}

// ListBackups returns the available backup archives, newest first.
func (c *Client) ListBackups(ctx context.Context) ([]Backup, error) {
	out, err := c.run(ctx, "backup", "list", "--json")
	if err != nil {
		return nil, err
	}
	var list []Backup
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &list); err != nil {
		return nil, fmt.Errorf("parse backup list: %w", err)
	}
	if list == nil {
		list = []Backup{}
	}
	return list, nil
}

// CreateBackup archives MTProxyL's settings and returns the new archive's name.
func (c *Client) CreateBackup(ctx context.Context) (string, error) {
	return c.CreateProtectedBackup(ctx, "")
}

func validBackupPassword(pw string) bool {
	return len(pw) > 0 && len(pw) <= 512 && !strings.ContainsAny(pw, "\r\n\x00")
}

func (c *Client) CreateProtectedBackup(ctx context.Context, pw string) (string, error) {
	var out string
	var err error
	if pw != "" {
		if !validBackupPassword(pw) || len([]rune(pw)) < 8 {
			return "", errors.New("Укажите пароль от 8 символов")
		}
		out, err = c.runWithStdin(ctx, pw+"\n"+pw+"\n", "backup", "encrypt", "--stdin")
	} else {
		out, err = c.run(ctx, "backup")
	}
	if err != nil {
		return "", err
	}
	// create_backup logs a human-readable line first and echoes the bare path
	// last, so the final non-empty line is the path.
	path := lastMeaningfulLine(out)
	name := filepath.Base(strings.TrimSpace(path))
	if err := ValidateBackupName(name); err != nil || (pw != "" && !strings.HasSuffix(name, ".enc")) {
		return "", fmt.Errorf("unexpected backup output %q", path)
	}
	return name, nil
}

type BackupRestore struct {
	Name     string `json:"name"`
	Password string `json:"password"`
	Part     string `json:"part"`
	Digest   string `json:"digest"`
}

var backupDigestRe = regexp.MustCompile(`^[0-9a-f]{64}$`)

func (r BackupRestore) Validate() error {
	if err := ValidateBackupName(r.Name); err != nil {
		return err
	}
	switch r.Part {
	case "", "all", "users", "upstreams", "availability":
	default:
		return errors.New("Неизвестный компонент")
	}
	if r.Digest != "" && !backupDigestRe.MatchString(r.Digest) {
		return errors.New("Неверная контрольная сумма")
	}
	if strings.HasSuffix(r.Name, ".enc") {
		if !validBackupPassword(r.Password) {
			return errors.New("Введите пароль архива")
		}
	} else if r.Password != "" {
		return errors.New("Обычная копия не требует пароля")
	}
	if (r.Part != "" || r.Password != "") && r.Digest == "" {
		return errors.New("Сначала проверьте архив")
	}
	return nil
}

func (c *Client) RestoreBackup(ctx context.Context, name string) (string, error) {
	return c.RestoreChecked(ctx, BackupRestore{Name: name})
}

func (c *Client) RestoreChecked(ctx context.Context, r BackupRestore) (string, error) {
	if err := r.Validate(); err != nil {
		return "", err
	}
	if r.Digest == "" {
		out, err := c.run(ctx, "restore", filepath.Join(c.cfg.BackupDir(), r.Name))
		return stripANSI(out), err
	}
	if r.Part == "" {
		r.Part = "all"
	}
	out, err := c.runWithStdin(ctx, r.Digest+"\n"+r.Password+"\n", "restore", "--checked", r.Part, r.Name)
	return stripANSI(out), err
}

// ResolveBackupPath validates name and returns its absolute path, for handlers
// that serve the archive for download.
func (c *Client) ResolveBackupPath(name string) (string, error) {
	if err := ValidateBackupName(name); err != nil {
		return "", err
	}
	return filepath.Join(c.cfg.BackupDir(), name), nil
}

// ReadBackup returns an archive's bytes through the privileged CLI: backups are
// root-owned 600, so the panel cannot open them directly.
// Output is raw — the ANSI stripper would corrupt gzip.
func (c *Client) ReadBackup(ctx context.Context, name string) ([]byte, error) {
	if err := ValidateBackupName(name); err != nil {
		return nil, err
	}
	out, err := c.run(ctx, "backup", "cat", name)
	if err != nil {
		// MTProxyL различает «нет такого файла» кодом 3, чтобы панель могла
		// ответить 404, а не «шлюз не смог» на обычное отсутствие бэкапа.
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) && exitErr.ExitCode() == 3 {
			return nil, fmt.Errorf("%w: %s", ErrBackupNotFound, name)
		}
		return nil, err
	}
	return []byte(out), nil
}

type BackupCheck struct {
	Digest    string   `json:"digest"`
	Parts     []string `json:"parts"`
	Members   []string `json:"members"`
	Missing   []string `json:"missing"`
	Files     int      `json:"files"`
	Changes   []string `json:"changes"`
	Users     *int     `json:"users"`
	Upstreams *int     `json:"upstreams"`
	External  bool     `json:"external"`
}

func (c *Client) VerifyBackup(ctx context.Context, name, pw string) (*BackupCheck, error) {
	if err := ValidateBackupName(name); err != nil {
		return nil, err
	}
	var input string
	if strings.HasSuffix(name, ".enc") {
		if !validBackupPassword(pw) {
			return nil, errors.New("Введите пароль архива")
		}
		input = pw + "\n"
	} else if pw != "" {
		return nil, errors.New("Проверьте тип архива")
	}
	out, err := c.runWithStdin(ctx, input, "doctor", "--backup", name)
	var result BackupCheck
	if err != nil || json.Unmarshal([]byte(out), &result) != nil || result.Files <= 0 || result.Changes == nil {
		return nil, errors.New("Не удалось проверить архив. Проверьте пароль, целостность, версию MTProxyL (от 1.8.33), Python 3 и права панели.")
	}
	return &result, nil
}
