package mtproxylctl

import (
	"context"
	"path/filepath"
	"strconv"
	"sync/atomic"
	"time"
)

// Один ограниченный набор чтений на экземпляр панели. Аргументы запросов и токены не служат ключами.
type readState struct {
	doctor         *SnapCache[*DoctorReport]
	revision       atomic.Uint64
	watch          []string
	users          *SnapCache[[]Secret]
	update         *SnapCache[*UpdateInfo]
	mode           *SnapCache[*ModeStatus]
	web            *SnapCache[*WebStatus]
	webParams      *SnapCache[[]WebParam]
	selfmask       *SnapCache[*SelfmaskStatus]
	selfmaskParams *SnapCache[[]SelfmaskParam]
	settings       *SnapCache[[]Setting]
	traffic        *SnapCache[*TrafficReport]
	stats          *SnapCache[*StatsOverview]
	egress         *SnapCache[*Egress]
	front          *SnapCache[*FrontStatus]
	certs          *SnapCache[*CertsStatus]
	shaping        *SnapCache[ShapingStatus]
	availability   *SnapCache[*AvailabilityState]
}

func (c *Client) files(names ...string) []string {
	if c.cfg.InstallDir == "" {
		return nil
	}
	paths := make([]string, 0, len(names))
	for _, name := range names {
		paths = append(paths, filepath.Join(c.cfg.InstallDir, name))
	}
	return paths
}

func newRead[T any](c *Client, load func(context.Context) (T, error), ttl time.Duration) *SnapCache[T] {
	return &SnapCache[T]{Load: load, Fresh: ttl, Strict: true, Watch: c.reads.watch, Timeout: min(c.cfg.Timeout(), time.Minute)}
}

func (c *Client) initReads() {
	c.reads.watch = c.files("settings.conf", "detect.conf", "selfmask-manager.conf", "selfmask-reanimator.conf", "expert.conf", "expert-target.conf", "mtproxy/telemt.toml", "mtdd/config.json", "mtdd/tune.json", "version")
	c.reads.doctor = newRead(c, c.loadDoctor, 0)
	c.reads.doctor.Keep = func(*DoctorReport) bool { return false }
	c.reads.mode = newRead(c, c.loadGetMode, 5*time.Second)
	c.reads.web = newRead(c, c.loadWebStatus, 6*time.Second)
	c.reads.webParams = newRead(c, c.loadWebParams, 20*time.Second)
	c.reads.selfmask = newRead(c, c.loadSelfmaskStatus, 6*time.Second)
	c.reads.selfmaskParams = newRead(c, c.loadSelfmaskParams, 20*time.Second)
	c.reads.settings = newRead(c, c.loadSettings, 20*time.Second)
	c.reads.traffic = newRead(c, c.loadTraffic, 2*time.Second)
	c.reads.stats = newRead(c, c.loadStats, 2*time.Second)
	c.reads.egress = newRead(c, c.loadGetEgress, 5*time.Second)
	c.reads.front = newRead(c, c.loadFrontStatus, 6*time.Second)
	c.reads.certs = newRead(c, c.loadCertsStatus, 10*time.Second)
	c.reads.shaping = newRead(c, c.loadShapingStatus, 5*time.Second)
	c.reads.availability = newRead(c, c.loadAvailabilityStatus, 5*time.Second)
	c.reads.availability.Watch = append(c.files("availability/last.json"), c.reads.watch...)
	c.reads.shaping.Watch = append(c.files("shaping.json"), c.reads.watch...)
	c.reads.traffic.Watch = append(c.files("secrets.conf"), c.reads.watch...)
	c.reads.users = newRead(c, c.ListSecrets, 10*time.Second)
	c.reads.users.Watch = c.reads.traffic.Watch
	c.reads.users.Strict = false
	c.reads.update = newRead(c, func(ctx context.Context) (*UpdateInfo, error) {
		info, err := c.CheckUpdate(ctx)
		if err == nil {
			info.CheckedAt = time.Now().Format(time.RFC3339)
		}
		return info, err
	}, time.Hour)
	c.reads.update.Watch = c.files("version", "mtproxyl.sh")
	c.reads.update.Keep = func(info *UpdateInfo) bool { return info.Error == "" }
}

func (c *Client) CachedUsers(ctx context.Context) ([]Secret, error) {
	return c.reads.users.Get(ctx)
}

func (c *Client) CachedUpdate(ctx context.Context, force bool) (*UpdateInfo, error) {
	if force {
		return c.reads.update.Refresh(ctx)
	}
	return c.reads.update.Get(ctx)
}

func (c *Client) InvalidateUsers() {
	c.reads.users.Invalidate()
	c.reads.traffic.Invalidate()
	c.reads.stats.Invalidate()
}

// StateRevision учитывает правки из CLI и завершение операций панели.
func (c *Client) StateRevision() string {
	return strconv.FormatUint(c.reads.revision.Load(), 10) + ":" + c.reads.mode.signature()
}

func (c *Client) invalidateReads() {
	c.reads.doctor.Invalidate()
	c.reads.revision.Add(1)
	c.reads.users.Invalidate()
	c.reads.mode.Invalidate()
	c.reads.web.Invalidate()
	c.reads.webParams.Invalidate()
	c.reads.selfmask.Invalidate()
	c.reads.selfmaskParams.Invalidate()
	c.reads.settings.Invalidate()
	c.reads.traffic.Invalidate()
	c.reads.stats.Invalidate()
	c.reads.egress.Invalidate()
	c.reads.front.Invalidate()
	c.reads.certs.Invalidate()
	c.reads.shaping.Invalidate()
	c.reads.availability.Invalidate()
}

// Никакая команда за пределами фиксированных SnapCache не попадает в кэш.
// Чтения и записи имеют отдельные места в очереди, чтобы опрос не задерживал сохранение.
func observation(args []string) bool {
	if len(args) == 0 {
		return false
	}
	switch args[0] {
	case "builder", "doctor", "update-check", "events", "egress", "metrics":
		return true
	case "stats", "traffic", "mode":
		return len(args) == 2 && args[1] == "--json"
	}
	if len(args) < 2 {
		return false
	}
	switch args[1] {
	case "status", "settable", "list", "json", "show", "--json", "snapshot", "details", "logs", "history", "hits", "export", "cat", "links", "versions", "overlay", "proxy-candidates", "test", "access", "haproxy-config":
		return true
	}
	return false
}

func (c *Client) afterWrite(args []string) {
	if len(args) == 0 {
		return
	}
	switch args[0] {
	case "secret", "devices", "quota":
		c.InvalidateUsers()
	case "stats":
		c.reads.stats.Invalidate()
		c.reads.traffic.Invalidate()
	case "availability":
		c.reads.availability.Invalidate()
	case "update", "restore":
		c.reads.update.Invalidate()
		c.invalidateReads()
	default:
		c.invalidateReads()
	}
}
