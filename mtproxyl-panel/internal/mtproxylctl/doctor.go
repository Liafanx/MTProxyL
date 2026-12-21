package mtproxylctl

import (
	"context"
	"encoding/json"
	"errors"
	"time"
)

type DoctorCheck struct {
	Group  string `json:"group"`
	Status string `json:"status"`
	Title  string `json:"title"`
	Detail string `json:"detail"`
	Hint   string `json:"hint"`
}
type DoctorReport struct {
	Version   string        `json:"version"`
	CheckedAt time.Time     `json:"checked_at"`
	Checks    []DoctorCheck `json:"checks"`
}

func (c *Client) Doctor(ctx context.Context) (*DoctorReport, error) {
	return c.reads.doctor.Get(ctx)
}

func (c *Client) loadDoctor(ctx context.Context) (*DoctorReport, error) {
	out, err := c.run(ctx, "doctor", "--json")
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errors.New("Не удалось запустить Doctor. Проверьте версию MTProxyL (от 1.8.33), права панели и наличие jq.")
	}
	var report DoctorReport
	invalid := errors.New("Некорректный отчёт Doctor. Проверьте mtproxyl doctor --json на сервере.")
	if json.Unmarshal([]byte(out), &report) != nil || len(report.Checks) == 0 || report.CheckedAt.IsZero() || report.Version == "" {
		return nil, invalid
	}
	for _, row := range report.Checks {
		if row.Group == "" || row.Title == "" || row.Detail == "" {
			return nil, invalid
		}
		switch row.Status {
		case "error", "warn", "ok", "skip", "info":
		default:
			return nil, invalid
		}
	}
	return &report, nil
}
