package mtproxylctl

import (
	"context"
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

type PanelAccess struct {
	Guarded         bool   `json:"guarded"`
	Installed       bool   `json:"installed"`
	Listen          string `json:"listen"`
	Port            int    `json:"port"`
	BasePath        string `json:"base_path"`
	Username        string `json:"username"`
	SelfmaskEnabled bool   `json:"selfmask_enabled"`
}

var (
	panelUserRe = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9._-]{0,63}$`)
	panelPathRe = regexp.MustCompile(`^/[A-Za-z0-9._/-]{1,128}$`)
)

func (c *Client) PanelAccess(ctx context.Context) (*PanelAccess, error) {
	out, err := c.run(ctx, "panel", "access", "--json")
	if err != nil {
		return nil, err
	}
	var res PanelAccess
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &res); err != nil {
		return nil, fmt.Errorf("panel access: %w", err)
	}
	return &res, nil
}

func accessFlag(guarded []bool) string {
	if len(guarded) > 0 && guarded[0] {
		return "--guard"
	}
	return "--defer-restart"
}

func (c *Client) SetPanelPort(ctx context.Context, port int, guarded ...bool) (string, error) {
	if port < 1 || port > 65535 {
		return "", fmt.Errorf("Порт должен быть от 1 до 65535")
	}
	out, err := c.run(ctx, "panel", "port", strconv.Itoa(port), accessFlag(guarded))
	return stripANSI(out), err
}

func (c *Client) SetPanelPath(ctx context.Context, rawPath string, guarded ...bool) (string, error) {
	p := strings.TrimSpace(rawPath)
	if p == "" || p == "/" || p == "-" {
		out, err := c.run(ctx, "panel", "path", "-", accessFlag(guarded))
		return stripANSI(out), err
	}
	if !strings.HasPrefix(p, "/") {
		p = "/" + p
	}
	p = strings.TrimRight(p, "/")
	if !panelPathRe.MatchString(p) || strings.Contains(p, "..") || strings.Contains(p, "//") {
		return "", fmt.Errorf("Некорректный путь: используйте латиницу, цифры, / _ . - (например /panel)")
	}
	out, err := c.run(ctx, "panel", "path", p, accessFlag(guarded))
	return stripANSI(out), err
}

func (c *Client) SetPanelUser(ctx context.Context, username string) (string, error) {
	u := strings.TrimSpace(username)
	if !panelUserRe.MatchString(u) {
		return "", fmt.Errorf("Логин: 1–64 символов (латиница, цифры, . _ -)")
	}
	out, err := c.run(ctx, "panel", "user", u, "--defer-restart")
	return stripANSI(out), err
}

func (c *Client) SetPanelPassword(ctx context.Context, password string) (string, error) {
	if len(password) < 6 || len(password) > 256 || strings.ContainsAny(password, "\r\n\x00") {
		return "", fmt.Errorf("Пароль: от 6 до 256 символов без переводов строк")
	}
	out, err := c.runWithStdin(ctx, password+"\n", "panel", "password", "--stdin", "--defer-restart")
	return stripANSI(out), err
}
