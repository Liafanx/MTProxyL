package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/Liafanx/mtproxyl-panel/internal/auth"
	"github.com/Liafanx/mtproxyl-panel/internal/mtproxylctl"
)

const notificationsFileName = "notifications-state.json"

// NotificationItem — одно актуальное уведомление в центре уведомлений панели.
type NotificationItem struct {
	ID          string `json:"id"`
	Category    string `json:"category"` // proxy | certs | availability | limits | update
	Severity    string `json:"severity"` // error | warn | info
	Title       string `json:"title"`
	Message     string `json:"message"`
	Link        string `json:"link,omitempty"`
	Fingerprint string `json:"fingerprint"`
	Read        bool   `json:"read"`
	Dismissed   bool   `json:"dismissed"`
}

// NotificationsResponse — ответ GET /api/mtproxyl/notifications и POST .../ack.
type NotificationsResponse struct {
	Items       []NotificationItem `json:"items"`
	Unread      int                `json:"unread"`
	Active      int                `json:"active"`
	Dismissed   int                `json:"dismissed"`
	MaxSeverity string             `json:"max_severity"` // error | warn | info | none
	CheckedAt   string             `json:"checked_at"`
}

type notifAck struct {
	Fingerprint string `json:"fingerprint"`
	Read        bool   `json:"read"`
	Dismissed   bool   `json:"dismissed"`
}

type notificationStore struct {
	path string

	mu        sync.Mutex
	acks      map[string]notifAck
	cachedRaw []NotificationItem
	cachedAt  time.Time
}

func newNotificationStore(dataDir string) *notificationStore {
	st := &notificationStore{acks: map[string]notifAck{}}
	if dataDir != "" {
		st.path = filepath.Join(dataDir, notificationsFileName)
		if data, err := os.ReadFile(st.path); err == nil {
			var saved map[string]notifAck
			if json.Unmarshal(data, &saved) == nil && saved != nil {
				st.acks = saved
			}
		}
	}
	return st
}

func (st *notificationStore) saveLocked() {
	if st.path == "" {
		return
	}
	if err := os.MkdirAll(filepath.Dir(st.path), 0o750); err != nil {
		return
	}
	data, err := json.MarshalIndent(st.acks, "", "  ")
	if err != nil {
		return
	}
	tmp := st.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return
	}
	_ = os.Rename(tmp, st.path)
}

func severityRank(s string) int {
	switch s {
	case "error":
		return 3
	case "warn":
		return 2
	case "info":
		return 1
	default:
		return 0
	}
}

func (st *notificationStore) collect(ctx context.Context, client *mtproxylctl.Client, refresh bool) []NotificationItem {
	st.mu.Lock()
	if !refresh && !st.cachedAt.IsZero() && time.Since(st.cachedAt) < 30*time.Second {
		out := make([]NotificationItem, len(st.cachedRaw))
		copy(out, st.cachedRaw)
		st.mu.Unlock()
		return out
	}
	st.mu.Unlock()

	var items []NotificationItem
	now := time.Now()

	// 1. Состояние движка прокси.
	mode, modeErr := client.GetMode(ctx)
	if modeErr == nil && mode != nil && !mode.ToolsOnly && !mode.Running {
		items = append(items, NotificationItem{
			ID:          "proxy:stopped",
			Category:    "proxy",
			Severity:    "error",
			Title:       "Движок прокси остановлен",
			Message:     "Служба прокси не запущена. Проверьте режим работы и журнал движка.",
			Link:        "/mode",
			Fingerprint: "stopped",
		})
	}

	// 2. Сертификаты и автопродление.
	var (
		certs *mtproxylctl.CertsStatus
		cerr  error
	)
	if refresh {
		certs, cerr = client.RefreshCertsStatus(ctx)
	} else {
		certs, cerr = client.CertsStatus(ctx)
	}
	if cerr == nil && certs != nil {
		for _, c := range certs.Certs {
			if c.Status == "ok" {
				continue
			}
			sev := "warn"
			if c.Status == "error" || c.Status == "expired" || c.Status == "urgent" {
				sev = "error"
			}
			msg := strings.Join(c.Problems, "; ")
			if msg == "" {
				msg = fmt.Sprintf("Статус сертификата %s: %s", c.Title, c.Status)
			}
			daysTag := "na"
			if c.DaysLeft != nil {
				daysTag = fmt.Sprintf("%d", *c.DaysLeft)
			}
			items = append(items, NotificationItem{
				ID:          "cert:" + c.ID,
				Category:    "certs",
				Severity:    sev,
				Title:       fmt.Sprintf("Сертификат: %s", c.Title),
				Message:     msg,
				Link:        "/certs",
				Fingerprint: fmt.Sprintf("%s|%s|%s|%s", c.Status, daysTag, c.LiveCheck, msg),
			})
		}
		ren := certs.Renewal
		if ren.LetsEncryptNeeded {
			var parts []string
			if !ren.CertbotInstalled {
				parts = append(parts, "certbot не установлен")
			} else if !ren.SchedulerActive {
				parts = append(parts, "расписание автопродления не активно")
			}
			if !ren.DeployHookCurrent {
				if ren.DeployHookExists {
					parts = append(parts, "deploy-hook устарел")
				} else {
					parts = append(parts, "deploy-hook отсутствует")
				}
			}
			if len(parts) > 0 {
				msg := "Проблема автопродления Let's Encrypt: " + strings.Join(parts, ", ") + "."
				items = append(items, NotificationItem{
					ID:          "cert:renewal",
					Category:    "certs",
					Severity:    "warn",
					Title:       "Автопродление сертификатов",
					Message:     msg,
					Link:        "/certs",
					Fingerprint: strings.Join(parts, "|"),
				})
			}
		}
	}

	// 3. Доступность из России.
	if av, err := client.AvailabilityStatus(ctx); err == nil && av != nil && av.Enabled && len(av.Result) > 0 {
		var res struct {
			Percentage    float64 `json:"percentage"`
			SuccessProbes int     `json:"success_probes"`
			TotalProbes   int     `json:"total_probes"`
			Error         string  `json:"error"`
		}
		if json.Unmarshal(av.Result, &res) == nil && res.Error == "" && res.TotalProbes > 0 {
			threshold := av.Threshold
			if threshold <= 0 {
				threshold = 50
			}
			if res.Percentage < float64(threshold) {
				sev := "warn"
				if res.Percentage == 0 || res.Percentage < float64(threshold)/2 {
					sev = "error"
				}
				pct := int(math.Round(res.Percentage))
				items = append(items, NotificationItem{
					ID:          "availability:low",
					Category:    "availability",
					Severity:    sev,
					Title:       "Доступность из России ниже порога",
					Message:     fmt.Sprintf("Доступно %d%% (%d из %d зондов, порог %d%%).", pct, res.SuccessProbes, res.TotalProbes, threshold),
					Link:        "/availability",
					Fingerprint: fmt.Sprintf("%s|%d|%d", sev, pct, threshold),
				})
			}
		}
	}

	// 4. Сроки доступа пользователей (только Manager).
	if modeErr == nil && mode != nil && mode.Mode == mtproxylctl.ModeManager && !mode.ToolsOnly {
		if users, err := client.CachedUsers(ctx); err == nil {
			for _, u := range users {
				if !u.Enabled || u.Expires == "" || u.Expires == "0" {
					continue
				}
				exp, err := time.Parse(time.RFC3339, u.Expires)
				if err != nil {
					continue
				}
				left := exp.Sub(now)
				link := "/users/" + url.PathEscape(u.Label)
				if left <= 0 {
					items = append(items, NotificationItem{
						ID:          "user:expired:" + u.Label,
						Category:    "limits",
						Severity:    "warn",
						Title:       fmt.Sprintf("Срок доступа истёк: %s", u.Label),
						Message:     fmt.Sprintf("Доступ пользователя «%s» истёк %s.", u.Label, exp.Format("02.01.2006")),
						Link:        link,
						Fingerprint: "expired|" + u.Expires,
					})
				} else if left <= 72*time.Hour {
					days := int(math.Ceil(left.Hours() / 24))
					items = append(items, NotificationItem{
						ID:          "user:expiring:" + u.Label,
						Category:    "limits",
						Severity:    "info",
						Title:       fmt.Sprintf("Скоро истечёт доступ: %s", u.Label),
						Message:     fmt.Sprintf("У пользователя «%s» осталось %d дн. (до %s).", u.Label, days, exp.Format("02.01.2006")),
						Link:        link,
						Fingerprint: fmt.Sprintf("expiring|%d|%s", days, u.Expires),
					})
				}
			}
		}
	}

	// 5. Обновление MTProxyL (из долгоживущего кэша, без лишних сетевых запросов).
	if upd, err := client.CachedUpdate(ctx, false); err == nil && upd != nil && upd.UpdateAvailable && upd.Latest != "" {
		items = append(items, NotificationItem{
			ID:          "update:mtproxyl",
			Category:    "update",
			Severity:    "info",
			Title:       fmt.Sprintf("Доступно обновление MTProxyL %s", upd.Latest),
			Message:     fmt.Sprintf("Установлена версия %s, доступна %s.", upd.Current, upd.Latest),
			Link:        "/update",
			Fingerprint: upd.Current + "->" + upd.Latest,
		})
	}

	st.mu.Lock()
	st.cachedRaw = items
	st.cachedAt = now
	out := make([]NotificationItem, len(items))
	copy(out, items)
	st.mu.Unlock()
	return out
}

func (st *notificationStore) buildResponse(raw []NotificationItem) NotificationsResponse {
	st.mu.Lock()
	defer st.mu.Unlock()

	items := make([]NotificationItem, 0, len(raw))
	unread := 0
	active := 0
	dismissed := 0
	maxRank := 0
	maxSev := "none"

	for _, it := range raw {
		if ack, ok := st.acks[it.ID]; ok && ack.Fingerprint == it.Fingerprint {
			it.Read = ack.Read
			it.Dismissed = ack.Dismissed
		}
		if it.Dismissed {
			dismissed++
		} else {
			active++
			if !it.Read {
				unread++
				if r := severityRank(it.Severity); r > maxRank {
					maxRank = r
					maxSev = it.Severity
				}
			}
		}
		items = append(items, it)
	}

	sort.Slice(items, func(i, j int) bool {
		if items[i].Dismissed != items[j].Dismissed {
			return !items[i].Dismissed
		}
		if items[i].Read != items[j].Read {
			return !items[i].Read
		}
		ri, rj := severityRank(items[i].Severity), severityRank(items[j].Severity)
		if ri != rj {
			return ri > rj
		}
		return items[i].ID < items[j].ID
	})

	checked := st.cachedAt
	if checked.IsZero() {
		checked = time.Now()
	}
	return NotificationsResponse{
		Items:       items,
		Unread:      unread,
		Active:      active,
		Dismissed:   dismissed,
		MaxSeverity: maxSev,
		CheckedAt:   checked.UTC().Format(time.RFC3339),
	}
}

func (st *notificationStore) applyAck(raw []NotificationItem, id string, all bool, action string) {
	st.mu.Lock()
	defer st.mu.Unlock()

	if action == "restore" && all {
		for k, v := range st.acks {
			v.Dismissed = false
			st.acks[k] = v
		}
		st.saveLocked()
		return
	}

	for _, it := range raw {
		if !all && it.ID != id {
			continue
		}
		cur := st.acks[it.ID]
		if cur.Fingerprint != it.Fingerprint {
			cur = notifAck{Fingerprint: it.Fingerprint}
		}
		switch action {
		case "read":
			cur.Read = true
		case "unread":
			cur.Read = false
		case "dismiss":
			cur.Read = true
			cur.Dismissed = true
		case "restore":
			cur.Dismissed = false
		}
		st.acks[it.ID] = cur
	}

	// Ограничиваем размер файла состояния, убирая давно неактуальные ключи.
	if len(st.acks) > 400 {
		present := make(map[string]struct{}, len(raw))
		for _, it := range raw {
			present[it.ID] = struct{}{}
		}
		for k := range st.acks {
			if _, ok := present[k]; !ok {
				delete(st.acks, k)
			}
		}
	}
	st.saveLocked()
}

// registerNotificationRoutes — центр уведомлений веб-панели.
func (s *Server) registerNotificationRoutes(
	mux *http.ServeMux,
	jwtSecret []byte,
	client *mtproxylctl.Client,
) {
	store := newNotificationStore(s.cfg.DataDir)

	protected := func(h http.HandlerFunc) http.Handler {
		return auth.RequireAuth(jwtSecret, h)
	}
	guard := func(w http.ResponseWriter) bool {
		if !client.Enabled() {
			writeError(w, http.StatusServiceUnavailable, "mtproxyl_disabled",
				"Интеграция с MTProxyL отключена в конфигурации панели")
			return false
		}
		return true
	}

	mux.Handle("GET /api/mtproxyl/notifications", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		refresh := r.URL.Query().Get("refresh") == "1"
		raw := store.collect(r.Context(), client, refresh)
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: store.buildResponse(raw)})
	}))

	mux.Handle("POST /api/mtproxyl/notifications/ack", protected(func(w http.ResponseWriter, r *http.Request) {
		if !guard(w) {
			return
		}
		var req struct {
			ID     string `json:"id"`
			All    bool   `json:"all"`
			Action string `json:"action"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
			writeError(w, http.StatusBadRequest, "bad_request", "Не удалось прочитать JSON запроса")
			return
		}
		switch req.Action {
		case "read", "unread", "dismiss", "restore":
		default:
			writeError(w, http.StatusBadRequest, "bad_request", "Допустимые действия: read, unread, dismiss, restore")
			return
		}
		if !req.All && strings.TrimSpace(req.ID) == "" {
			writeError(w, http.StatusBadRequest, "bad_request", "Укажите id уведомления или all: true")
			return
		}
		raw := store.collect(r.Context(), client, false)
		store.applyAck(raw, req.ID, req.All, req.Action)
		writeJSON(w, http.StatusOK, jsonResponse{OK: true, Data: store.buildResponse(raw)})
	}))
}
