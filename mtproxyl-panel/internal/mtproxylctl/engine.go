package mtproxylctl

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
)

// ErrEngineUnsupported means the installed MTProxyL predates `engine versions`.
var ErrEngineUnsupported = errors.New(
	"установленный MTProxyL не умеет отдавать версии движка — обновите его: mtproxyl update")

// EngineRelease is one published telemt release.
type EngineRelease struct {
	Version string `json:"version,omitempty"`
	Tag     string `json:"tag"`
	Name    string `json:"name"`
	Date    string `json:"date"`
}

// EngineVersions is `mtproxyl engine versions`.
type EngineVersions struct {
	CurrentVersion string `json:"current_version,omitempty"`
	// Backend is docker or binary.
	Backend         string `json:"backend"`
	Current         string `json:"current"`
	Binary          bool   `json:"binary"`
	DockerAvailable bool   `json:"docker_available"`
	// Local lists versions already on disk: those roll back without network.
	Local    []string        `json:"local"`
	Releases []EngineRelease `json:"releases"`
	// Target is the Reanimator target: only its telemt binary is swapped, the
	// target config stays untouched. Supported is false for a Docker target.
	Target     bool   `json:"target"`
	Supported  bool   `json:"supported"`
	Reason     string `json:"reason,omitempty"`
	BinPath    string `json:"bin_path,omitempty"`
	ConfigPath string `json:"config_path,omitempty"`
	// Service — имя службы бинарного движка; ServiceNaming — random или
	// standard (mtproxyl-telemt).
	Service       string `json:"service,omitempty"`
	ServiceNaming string `json:"service_naming,omitempty"`
}

type EngineCleanupCandidate struct {
	Reference string `json:"reference"`
	ID        string `json:"id"`
	Size      string `json:"size"`
}

type EngineCleanupPreview struct {
	Candidates []EngineCleanupCandidate `json:"candidates"`
}

func (c *Client) EngineCleanupPreview(ctx context.Context) (*EngineCleanupPreview, error) {
	out, err := c.run(ctx, "engine", "cleanup", "--json")
	if err != nil {
		return nil, err
	}
	var preview EngineCleanupPreview
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &preview); err != nil {
		return nil, fmt.Errorf("не удалось прочитать список очистки: обновите MTProxyL")
	}
	if preview.Candidates == nil {
		return nil, fmt.Errorf("установленный MTProxyL не возвращает список очистки")
	}
	return &preview, nil
}

func (c *Client) EngineCleanup(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "engine", "cleanup", "--yes")
	return stripANSI(out), err
}

// engineTagRe bounds what may travel to the CLI as a version argument. The tag
// goes as one argv element, but it also ends up in a URL and a file name.
var engineTagRe = regexp.MustCompile(`^v?[0-9A-Za-z][0-9A-Za-z._-]{0,39}$`)

// ValidateEngineTag rejects anything that is not a plausible version tag.
func ValidateEngineTag(tag string) error {
	t := strings.TrimSpace(tag)
	if t == "" {
		return fmt.Errorf("версия не указана")
	}
	if !engineTagRe.MatchString(t) {
		return fmt.Errorf("недопустимая версия: %s", tag)
	}
	return nil
}

// EngineVersions asks MTProxyL what is installed and what is published.
func (c *Client) EngineVersions(ctx context.Context) (*EngineVersions, error) {
	out, err := c.run(ctx, "engine", "versions")
	if err != nil {
		var ce *CommandError
		if errors.As(err, &ce) && strings.Contains(ce.Output, "Использование") {
			return nil, ErrEngineUnsupported
		}
		return nil, err
	}
	var v EngineVersions
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &v); err != nil {
		// Не JSON — команда неизвестна и скрипт напечатал свою справку.
		return nil, ErrEngineUnsupported
	}
	return &v, nil
}

// EngineUpdate installs a published telemt version.
func (c *Client) EngineUpdate(ctx context.Context, tag string) (string, error) {
	if err := ValidateEngineTag(tag); err != nil {
		return "", err
	}
	out, err := c.run(ctx, "engine", "update", strings.TrimSpace(tag))
	return stripANSI(out), err
}

// EngineServiceName переименовывает службу и бинарник движка: random выдаёт
// новое случайное имя, standard возвращает mtproxyl-telemt.
func (c *Client) EngineServiceName(ctx context.Context, naming string) (string, error) {
	if naming != "random" && naming != "standard" {
		return "", fmt.Errorf("имя службы: random или standard")
	}
	out, err := c.run(ctx, "engine", "service-name", naming)
	return stripANSI(out), err
}

// EngineRollback switches back to a version already on disk. An empty tag means
// "the previous one" and is the only form the binary carrier understands.
func (c *Client) EngineRollback(ctx context.Context, tag string) (string, error) {
	t := strings.TrimSpace(tag)
	if t == "" {
		out, err := c.run(ctx, "engine", "rollback", "--yes")
		return stripANSI(out), err
	}
	if err := ValidateEngineTag(t); err != nil {
		return "", err
	}
	out, err := c.run(ctx, "engine", "rollback", t)
	return stripANSI(out), err
}

// EngineKindPlan describes configuration changes required by an engine switch.
type EngineKindPlan struct {
	MtddChannel string   `json:"mtdd_channel,omitempty"`
	From        string   `json:"from"`
	To          string   `json:"to"`
	Blockers    []string `json:"blockers"`
	Changes     []string `json:"changes"`
}

func (c *Client) EngineKindPlan(ctx context.Context, kind string) (*EngineKindPlan, error) {
	if kind != "mtdd" && kind != "telemt" {
		return nil, fmt.Errorf("неизвестный движок %q", kind)
	}
	out, err := c.run(ctx, "engine", "kind", kind, "--plan")
	if err != nil {
		return nil, err
	}
	var plan EngineKindPlan
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &plan); err != nil {
		return nil, err
	}
	return &plan, nil
}

var mtddChannelRE = regexp.MustCompile(`^(main|dev|v?[0-9]+\.[0-9]+\.[0-9]+(-mtproxyl\.[0-9]+)?)$`)

func ValidEngineSwitch(kind, channel string) bool {
	if kind == "telemt" {
		return channel == ""
	}
	return kind == "mtdd" && (channel == "" || mtddChannelRE.MatchString(channel))
}

func (c *Client) EngineKindSwitch(ctx context.Context, kind, channel string) (string, error) {
	if !ValidEngineSwitch(kind, channel) {
		return "", fmt.Errorf("некорректный движок или канал mtdd")
	}
	args := []string{"engine", "kind", kind}
	if channel != "" {
		args = append(args, "--mtdd-channel", strings.TrimPrefix(channel, "v"))
	}
	out, err := c.run(ctx, append(args, "--yes")...)
	return stripANSI(out), err
}
