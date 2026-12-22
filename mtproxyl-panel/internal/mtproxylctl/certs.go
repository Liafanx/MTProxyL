package mtproxylctl

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
)

// CertInfo — одна запись сертификата из `mtproxyl certs status --json`.
type CertInfo struct {
	ID           string   `json:"id"`
	Role         string   `json:"role"`
	Title        string   `json:"title"`
	Domain       string   `json:"domain"`
	Domains      []string `json:"domains"`
	Mode         string   `json:"mode"`
	CertPath     string   `json:"cert_path"`
	Exists       bool     `json:"exists"`
	KeyMatches   *bool    `json:"key_matches"`
	SanOK        bool     `json:"san_ok"`
	Issuer       string   `json:"issuer"`
	NotBefore    string   `json:"not_before"`
	NotAfter     string   `json:"not_after"`
	DaysLeft     *int     `json:"days_left"`
	Fingerprint  string   `json:"fingerprint"`
	LivePort     int      `json:"live_port"`
	LiveCheck    string   `json:"live_check"`
	SourceSynced *bool    `json:"source_synced"`
	Status       string   `json:"status"`
	Problems     []string `json:"problems"`
}

// CertRenewalStatus — состояние certbot, расписания, deploy-hook и порта 80.
type CertRenewalStatus struct {
	CertbotInstalled  bool   `json:"certbot_installed"`
	RenewalConfigs    int    `json:"renewal_configs"`
	Scheduler         string `json:"scheduler"`
	SchedulerActive   bool   `json:"scheduler_active"`
	NextRun           string `json:"next_run"`
	DeployHookPath    string `json:"deploy_hook_path"`
	DeployHookExists  bool   `json:"deploy_hook_exists"`
	DeployHookCurrent bool   `json:"deploy_hook_current"`
	Port80Status      string `json:"port80_status"`
	Port80Holder      string `json:"port80_holder"`
	LetsEncryptNeeded bool   `json:"letsencrypt_needed"`
}

// CertsSummary — агрегированная сводка по всем сертификатам.
type CertsSummary struct {
	Total          int  `json:"total"`
	OK             int  `json:"ok"`
	Warn           int  `json:"warn"`
	Urgent         int  `json:"urgent"`
	Error          int  `json:"error"`
	MinDaysLeft    *int `json:"min_days_left"`
	NeedsAttention bool `json:"needs_attention"`
}

// CertsStatus — ответ `mtproxyl certs status --json`.
type CertsStatus struct {
	Certs   []CertInfo        `json:"certs"`
	Renewal CertRenewalStatus `json:"renewal"`
	Summary CertsSummary      `json:"summary"`
}

// ErrCertsUnsupported — установленный MTProxyL без команды certs.
var ErrCertsUnsupported = fmt.Errorf("MTProxyL без модуля обслуживания сертификатов")

func (c *Client) CertsStatus(ctx context.Context) (*CertsStatus, error) {
	return c.reads.certs.Get(ctx)
}

func (c *Client) RefreshCertsStatus(ctx context.Context) (*CertsStatus, error) {
	return c.reads.certs.Refresh(ctx)
}

func (c *Client) loadCertsStatus(ctx context.Context) (*CertsStatus, error) {
	out, err := c.run(ctx, "certs", "status", "--json")
	if err != nil {
		if strings.Contains(err.Error(), "Неизвестная команда") || strings.Contains(err.Error(), "not allowed") {
			return nil, ErrCertsUnsupported
		}
		return nil, err
	}
	var st CertsStatus
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &st); err != nil {
		return nil, ErrCertsUnsupported
	}
	if st.Certs == nil {
		st.Certs = []CertInfo{}
	}
	return &st, nil
}

func (c *Client) CertsCheck(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "certs", "check")
	return stripANSI(out), err
}

func (c *Client) CertsApply(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "certs", "apply")
	return stripANSI(out), err
}

func (c *Client) CertsRenew(ctx context.Context, force bool) (string, error) {
	args := []string{"certs", "renew"}
	if force {
		args = append(args, "--force")
	}
	out, err := c.run(ctx, args...)
	return stripANSI(out), err
}

func (c *Client) CertsRepairRenew(ctx context.Context) (string, error) {
	out, err := c.run(ctx, "certs", "repair-renew")
	return stripANSI(out), err
}
