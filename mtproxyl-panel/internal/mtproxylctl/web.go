package mtproxylctl

import (
	"context"
	"encoding/json"
	"fmt"
	"regexp"
	"strings"
)

// WebStatus is the output of `mtproxyl web json`.
type WebStatus struct {
	Enabled        bool   `json:"enabled"`
	ProxyMode      string `json:"proxy_mode"`
	MTProtoEnabled *bool  `json:"mtproto_enabled,omitempty"`
	Frontend       string `json:"frontend"`
	HAProxyReady   bool   `json:"haproxy_ready"`
	HAProxyCert    string `json:"haproxy_cert"`
	// Layout is "shared" (one public port split by SNI) or "split" (WEB gets
	// its own port and the proxy keeps PROXY_PORT untouched).
	Layout         string   `json:"layout"`
	PublicPort     int      `json:"public_port"`
	ProxyPort      int      `json:"proxy_port"`
	Domain         string   `json:"domain"`
	Hosts          []string `json:"hosts,omitempty"`
	HostsSupported bool     `json:"hosts_supported"`
	DecoyResolve   string   `json:"decoy_resolve,omitempty"`
	Carrier        string   `json:"carrier"`
	// Carriers is the negotiation order before Carrier, comma-separated;
	// empty disables negotiation. It needs telemt 3.5.4+.
	Carriers          string `json:"carriers"`
	CarriersSupported bool   `json:"carriers_supported"`
	SecretMode        string `json:"secret_mode"`
	PublicAddr        string `json:"public_addr"`
	ListenPort        int    `json:"listen_port"`
	TLSPort           int    `json:"tls_port"`
	MTProxyPort       int    `json:"mtproxy_port"`
	DecoyMode         string `json:"decoy_mode"`
	DecoySource       string `json:"decoy_source"`
	DecoyDir          string `json:"decoy_dir"`
	Debug             bool   `json:"debug"`
	// Sideband is true when bridge pages report lifecycle events to /web-status.
	Sideband bool `json:"sideband"`
	// BasePath is the path actually written to the engine config; the saved
	// value stays in BasePathSaved while the engine is older than 3.5.8.
	BasePath      string `json:"base_path"`
	BasePathSaved string `json:"base_path_saved"`
	PathSupported bool   `json:"path_supported"`
	// Problems is a semicolon-separated list of preflight blockers. Empty means
	// the mode can be switched on.
	Problems string `json:"problems"`
	// Owner is "mtproxyl" when MTProxyL manages WEB (always in manager mode)
	// and "target" when the reanimator target's owner configured it.
	Owner         string `json:"owner,omitempty"`
	Reanimator    bool   `json:"reanimator,omitempty"`
	EngineVersion string `json:"engine_version,omitempty"`
	// Front/FrontTitle — держатель заглушки (nginx, caddy, haproxy).
	Front               string `json:"front,omitempty"`
	FrontTitle          string `json:"front_title,omitempty"`
	MTDDDirectSupported bool   `json:"mtdd_direct_supported,omitempty"`
	MTDDDirectEnabled   bool   `json:"mtdd_direct_enabled,omitempty"`
	MTDDDirectActive    bool   `json:"mtdd_direct_active,omitempty"`
}

// WebStatus reports the current WEB proxy configuration.
func (c *Client) WebStatus(ctx context.Context) (*WebStatus, error) {
	return c.reads.web.Get(ctx)
}

func (c *Client) loadWebStatus(ctx context.Context) (*WebStatus, error) {
	out, err := c.run(ctx, "web", "json")
	if err != nil {
		return nil, err
	}
	var st WebStatus
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &st); err != nil {
		return nil, fmt.Errorf("parse web output: %w", err)
	}
	return &st, nil
}

// WebEnable turns WEB mode on. It moves listeners and rewrites the nginx
// config, so it is slow enough to belong in the operation runner.
func (c *Client) WebEnable(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "web", "enable")
	return stripANSI(out), err
}

// WebDisable turns WEB mode off and hands the public port back to the engine.
func (c *Client) WebDisable(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "web", "disable")
	return stripANSI(out), err
}

func (c *Client) WebDirect(ctx context.Context, action string) (string, error) {
	if action != "on" && action != "off" {
		return "", fmt.Errorf("unknown direct WEB action %q", action)
	}
	out, err := c.run(ctx, "web", "direct", action)
	return stripANSI(out), err
}

func (c *Client) WebMode(ctx context.Context, mode string) (string, error) {
	if mode != "web" && mode != "combined" {
		return "", fmt.Errorf("unknown WEB mode %q", mode)
	}
	out, err := c.run(ctx, "web", "mode", mode)
	return stripANSI(out), err
}

// WebSync reconciles the [[web.vhosts.profiles]] entries with the user list.
// The engine creates neither: a user added through /v1/users lands in
// [access.users] only, and without a profile it gets no WEB link at all.
func (c *Client) WebSync(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "web", "sync")
	return stripANSI(out), err
}

// WebLinks returns the tg://webproxy links. The engine API does not expose
// them — its user links cover only classic, secure and TLS — so MTProxyL
// builds them itself.
func (c *Client) WebLinks(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "web", "links")
	return stripANSI(out), err
}

// WebHAProxyConfig returns the fragment generated for the selected WEB mode.
func (c *Client) WebHAProxyConfig(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "web", "haproxy-config")
	return stripANSI(out), err
}

// WebParam is one entry of the settable-parameter catalog.
type WebParam struct {
	Key         string `json:"key"`
	Validator   string `json:"validator"`
	Description string `json:"desc"`
	Value       string `json:"value"`
}

// WebParams lists what the UI may change.
func (c *Client) WebParams(ctx context.Context) ([]WebParam, error) {
	return c.reads.webParams.Get(ctx)
}

func (c *Client) loadWebParams(ctx context.Context) ([]WebParam, error) {
	out, err := c.run(ctx, "web", "settable")
	if err != nil {
		return nil, err
	}
	var params []WebParam
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &params); err != nil {
		return nil, fmt.Errorf("parse web params: %w", err)
	}
	return params, nil
}

// webKeyRe bounds parameter names, which become CLI arguments.
var webKeyRe = regexp.MustCompile(`^WEB_[A-Z0-9_]{1,63}$`)

// webValueRe allows what real values look like: domains, paths, URLs, ports,
// carrier names and booleans.
var webValueRe = regexp.MustCompile(`^[A-Za-z0-9_.:/,@%+-]*$`)

// ValidateWebParam checks a key/value pair before it reaches the CLI.
func ValidateWebParam(key, value string) error {
	if !webKeyRe.MatchString(key) {
		return fmt.Errorf("invalid parameter name %q", key)
	}
	if key == "WEB_HOSTS" {
		if len(value) > 8192 || !regexp.MustCompile(`^[A-Za-z0-9_.,* -]*$`).MatchString(value) || strings.HasPrefix(strings.TrimSpace(value), "-") {
			return fmt.Errorf("invalid WEB hosts list")
		}
		return nil
	}
	if len(value) > 512 {
		return fmt.Errorf("value too long")
	}
	if !webValueRe.MatchString(value) {
		return fmt.Errorf("value contains unsupported characters")
	}
	// A leading dash would be read as an option rather than as the value.
	if strings.HasPrefix(value, "-") {
		return fmt.Errorf("value must not start with a dash")
	}
	return nil
}

// WebSet stores one parameter. Applying it is a separate step: enabling
// rebuilds both the engine config and the nginx one.
func (c *Client) WebSet(ctx context.Context, key, value string) (string, error) {
	if err := ValidateWebParam(key, value); err != nil {
		return "", err
	}
	out, err := c.run(ctx, "web", "set", key, value)
	return stripANSI(out), err
}

// WebTLS updates the certificate pair together, so mtdd validates a complete configuration.
func (c *Client) WebTLS(ctx context.Context, cert, key string, off bool) (string, error) {
	if off {
		out, err := c.run(ctx, "web", "tls", "off")
		return stripANSI(out), err
	}
	for _, p := range []string{cert, key} {
		if !strings.HasPrefix(p, "/") || len(p) > 4096 || strings.ContainsAny(p, "\x00\n\r") || strings.Contains(p, "..") {
			return "", fmt.Errorf("укажите абсолютные пути к PEM-файлам")
		}
	}
	out, err := c.run(ctx, "web", "tls", cert, key)
	return stripANSI(out), err
}
