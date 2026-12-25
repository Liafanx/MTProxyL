package telemt_config

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"log"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/pelletier/go-toml/v2"
)

// ReadConfig reads Telemt config file and returns content with hash
func ReadConfig(configPath string) (content string, hash string, err error) {
	// Security: prevent path traversal
	if strings.Contains(configPath, "..") {
		return "", "", fmt.Errorf("invalid config path")
	}

	data, err := os.ReadFile(configPath)
	if err != nil {
		return "", "", fmt.Errorf("read config: %w", err)
	}

	content = string(data)
	hash = calculateHash(data)
	return content, hash, nil
}

// SaveConfig saves Telemt config with backup
func SaveConfig(configPath, content string) (newHash string, err error) {
	// Security: prevent path traversal
	if strings.Contains(configPath, "..") {
		return "", fmt.Errorf("invalid config path")
	}

	// Validate TOML syntax
	var testMap map[string]interface{}
	if err := toml.Unmarshal([]byte(content), &testMap); err != nil {
		return "", fmt.Errorf("invalid TOML syntax: %w", err)
	}

	// Strip underscores from integer literals (e.g. 8_443 → 8443)
	content = removeIntegerUnderscores(content)

	// Convert inline empty tables (e.g. `key = {}`) to proper TOML sections.
	// Telemt does not understand inline empty tables and they cause duplicate
	// key errors when Telemt rewrites the config on hot-reload.
	content = inlineTablesToSections(content)

	// Create backup
	timestamp := time.Now().Format("20060102-150405")
	backupPath := fmt.Sprintf("%s.backup.%s", configPath, timestamp)
	if err := createBackup(configPath, backupPath); err != nil {
		return "", fmt.Errorf("create backup: %w", err)
	}

	// Write in place, preserving the inode.
	// The panel is unprivileged and edits Telemt's config through group
	// membership, not ownership. Temp-then-rename would create a new inode owned
	// by the panel, and restoring Telemt's owner needs root — locking one of them
	// out. The backup above covers the now non-atomic write.
	if err := writeConfigInPlace(configPath, content); err != nil {
		return "", fmt.Errorf("write config: %w", err)
	}

	// Touch the file to trigger Telemt config hot-reload
	// (rename alone may not fire inotify MODIFY event)
	now := time.Now()
	_ = os.Chtimes(configPath, now, now)

	newHash = calculateHash([]byte(content))
	return newHash, nil
}

// QuickUpdate updates specific fields in config
func QuickUpdate(configPath string, updates map[string]interface{}) (newHash string, err error) {
	// Security: prevent path traversal
	if strings.Contains(configPath, "..") {
		return "", fmt.Errorf("invalid config path")
	}

	// Read current config
	data, err := os.ReadFile(configPath)
	if err != nil {
		return "", fmt.Errorf("read config: %w", err)
	}

	// Parse to map
	var config map[string]interface{}
	if err := toml.Unmarshal(data, &config); err != nil {
		return "", fmt.Errorf("parse config: %w", err)
	}

	// Apply updates (support nested keys via dot notation)
	for key, value := range updates {
		if value == nil {
			// Delete key
			deleteNestedKey(config, key)
		} else {
			// Set key
			setNestedKey(config, key, value)
		}
	}

	// Serialize back to TOML
	newContent, err := toml.Marshal(config)
	if err != nil {
		return "", fmt.Errorf("marshal config: %w", err)
	}

	// Remove underscores from integer literals (go-toml/v2 formats 8443 as 8_443)
	cleaned := removeIntegerUnderscores(string(newContent))

	// Save
	return SaveConfig(configPath, cleaned)
}

// Helper: set nested key like "server.port" = 443
func setNestedKey(m map[string]interface{}, key string, value interface{}) {
	parts := strings.Split(key, ".")
	current := m

	for i := 0; i < len(parts)-1; i++ {
		part := parts[i]
		if _, ok := current[part]; !ok {
			current[part] = make(map[string]interface{})
		}
		if nested, ok := current[part].(map[string]interface{}); ok {
			current = nested
		} else {
			// Can't traverse further, create new map
			newMap := make(map[string]interface{})
			current[part] = newMap
			current = newMap
		}
	}

	current[parts[len(parts)-1]] = value
}

// Helper: delete nested key
func deleteNestedKey(m map[string]interface{}, key string) {
	parts := strings.Split(key, ".")
	current := m

	for i := 0; i < len(parts)-1; i++ {
		part := parts[i]
		if nested, ok := current[part].(map[string]interface{}); ok {
			current = nested
		} else {
			return // path doesn't exist
		}
	}

	delete(current, parts[len(parts)-1])
}

var reInlineEmptyTable = regexp.MustCompile(`(?m)^(\w+)\s*=\s*\{\s*\}\s*$`)

// inlineTablesToSections converts inline empty tables like `key = {}`
// to proper TOML sections like `[parent.key]`.
// Telemt doesn't understand inline empty tables.
func inlineTablesToSections(s string) string {
	lines := strings.Split(s, "\n")
	var result []string
	currentSection := ""

	for _, line := range lines {
		trimmed := strings.TrimSpace(line)

		// Track current section
		if strings.HasPrefix(trimmed, "[") && strings.HasSuffix(trimmed, "]") && !strings.HasPrefix(trimmed, "[[") {
			currentSection = trimmed[1 : len(trimmed)-1]
			result = append(result, line)
			continue
		}

		if m := reInlineEmptyTable.FindStringSubmatch(trimmed); m != nil {
			key := m[1]
			fullSection := key
			if currentSection != "" {
				fullSection = currentSection + "." + key
			}
			result = append(result, "")
			result = append(result, "["+fullSection+"]")
			continue
		}

		result = append(result, line)
	}

	return strings.Join(result, "\n")
}

// removeIntegerUnderscores strips underscores ONLY from unquoted TOML numeric
// literals in values (e.g. 8_443 → 8443), never touching keys, strings or comments.
func removeIntegerUnderscores(s string) string {
	const tripleBasic = "\"\"\""
	const tripleLit = "'''"
	lines := strings.Split(s, "\n")
	inTripleBasic := false
	inTripleLit := false
	for li, line := range lines {
		var b strings.Builder
		b.Grow(len(line))
		inBasic := false
		inLit := false
		afterEq := false
		i := 0
		n := len(line)
		for i < n {
			if inTripleBasic {
				if line[i] == '\\' && i+1 < n {
					b.WriteByte(line[i])
					b.WriteByte(line[i+1])
					i += 2
					continue
				}
				if i+2 < n && line[i:i+3] == tripleBasic {
					b.WriteString(tripleBasic)
					inTripleBasic = false
					i += 3
					continue
				}
				b.WriteByte(line[i])
				i++
				continue
			}
			if inTripleLit {
				if i+2 < n && line[i:i+3] == tripleLit {
					b.WriteString(tripleLit)
					inTripleLit = false
					i += 3
					continue
				}
				b.WriteByte(line[i])
				i++
				continue
			}
			if inBasic {
				if line[i] == '\\' && i+1 < n {
					b.WriteByte(line[i])
					b.WriteByte(line[i+1])
					i += 2
					continue
				}
				if line[i] == '"' {
					inBasic = false
				}
				b.WriteByte(line[i])
				i++
				continue
			}
			if inLit {
				if line[i] == '\'' {
					inLit = false
				}
				b.WriteByte(line[i])
				i++
				continue
			}
			ch := line[i]
			if ch == '#' {
				b.WriteString(line[i:])
				break
			}
			if i+2 < n && line[i:i+3] == tripleBasic {
				b.WriteString(tripleBasic)
				inTripleBasic = true
				i += 3
				continue
			}
			if i+2 < n && line[i:i+3] == tripleLit {
				b.WriteString(tripleLit)
				inTripleLit = true
				i += 3
				continue
			}
			if ch == '"' {
				inBasic = true
				b.WriteByte(ch)
				i++
				continue
			}
			if ch == '\'' {
				inLit = true
				b.WriteByte(ch)
				i++
				continue
			}
			if ch == '=' && !afterEq {
				afterEq = true
				b.WriteByte(ch)
				i++
				continue
			}
			if afterEq && ch == '_' && i > 0 && i+1 < n &&
				line[i-1] >= '0' && line[i-1] <= '9' &&
				line[i+1] >= '0' && line[i+1] <= '9' {
				i++
				continue
			}
			b.WriteByte(ch)
			i++
		}
		lines[li] = b.String()
	}
	return strings.Join(lines, "\n")
}

// writeConfigInPlace truncates and rewrites the existing file so its inode —
// and with it owner, group and mode — is preserved. Created fresh if absent.
func writeConfigInPlace(path, content string) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_TRUNC, 0)
	if err != nil {
		if os.IsNotExist(err) {
			return os.WriteFile(path, []byte(content), 0o600)
		}
		return err
	}
	if _, werr := f.WriteString(content); werr != nil {
		f.Close()
		return werr
	}
	if serr := f.Sync(); serr != nil {
		f.Close()
		return serr
	}
	return f.Close()
}

func createBackup(src, dst string) error {
	srcStat, err := os.Stat(src)
	if err != nil {
		if os.IsNotExist(err) {
			return nil // no file to backup
		}
		return err
	}
	data, err := os.ReadFile(src)
	if err != nil {
		return err
	}
	if err := os.WriteFile(dst, data, srcStat.Mode().Perm()); err != nil {
		return err
	}
	// Best-effort: the backup is a panel-owned safety copy. Restoring the
	// original owner needs root, which the unprivileged panel lacks, so a
	// failure here is logged but must not fail the save.
	if err := preserveFileOwnership(dst, srcStat); err != nil {
		log.Printf("[telemt_config] preserve backup ownership %s: %v", dst, err)
	}
	return nil
}

func calculateHash(data []byte) string {
	h := sha256.Sum256(data)
	return hex.EncodeToString(h[:])
}

// Hash returns the sha256 hex digest of content, matching the revision scheme
// used by ReadConfig and the Telemt API.
func Hash(content string) string { return calculateHash([]byte(content)) }
