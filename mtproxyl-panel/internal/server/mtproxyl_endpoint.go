package server

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"sync"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
	"github.com/Liafanx/mtproxyl-panel/internal/geoip"
	"github.com/Liafanx/mtproxyl-panel/internal/mtproxylctl"
)

// apiEndpointMismatch reports, in Russian, that the panel is polling a different
// engine than the current mode owns — or "" when they agree. The telemt URL is
// fixed at install time and a mode switch does not rewrite it.
func apiEndpointMismatch(telemtURL string, st *mtproxylctl.ModeStatus) string {
	if st == nil || st.APIPort <= 0 {
		return ""
	}
	// К цели mtdd панель по url не ходит: её ответы собирает mtddshim
	// из снимка MTProxyL, так что порт в config.toml тут ни при чём.
	if st.IsMtdd() {
		return ""
	}
	if !st.APIEnabled {
		return fmt.Sprintf(
			"В конфиге движка этого режима REST API выключен ([server.api] enabled = false в %s). "+
				"Данные ниже приходят не от него — панель опрашивает %s.",
			st.EngineConfig, displayURL(telemtURL))
	}
	port := portOf(telemtURL)
	if port == 0 || port == st.APIPort {
		return ""
	}
	modeName := "Manager"
	if st.Mode == mtproxylctl.ModeReanimator {
		modeName = "Reanimator"
	}
	return fmt.Sprintf(
		"Панель опрашивает API на порту %d, а движок режима %s слушает на %d (%s). "+
			"Пользователи, трафик и статус ниже относятся к другому движку. "+
			"Поправьте url в /etc/mtproxyl-panel/config.toml и перезапустите панель: "+
			"mtproxyl panel restart",
		port, modeName, st.APIPort, st.EngineConfig)
}

func portOf(raw string) int {
	u, err := url.Parse(raw)
	if err != nil {
		return 0
	}
	if p := u.Port(); p != "" {
		n, err := strconv.Atoi(p)
		if err == nil {
			return n
		}
		return 0
	}
	switch u.Scheme {
	case "https":
		return 443
	case "http":
		return 80
	}
	return 0
}

// displayURL trims a URL to host:port for messages.
func displayURL(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return raw
	}
	if host, port, err := net.SplitHostPort(u.Host); err == nil {
		return net.JoinHostPort(host, port)
	}
	return u.Host
}

// geoipCache holds the lazily-opened GeoIP database. The panel is unprivileged
// and cannot watch for a database installed later by the CLI, so every lookup
// re-resolves the candidate paths until one succeeds.
var geoipCache struct {
	mu     sync.Mutex
	lookup *geoip.Lookup
}

// getGeoIPLookup returns the current database, opening it on first success.
func getGeoIPLookup(cfg *config.Config) *geoip.Lookup {
	geoipCache.mu.Lock()
	defer geoipCache.mu.Unlock()
	if geoipCache.lookup != nil {
		return geoipCache.lookup
	}

	dbPath, asnPath := cfg.GeoIP.DBPath, cfg.GeoIP.ASNDBPath
	if dbPath == "" {
		dbPath, asnPath = config.ResolveGeoIPPaths(cfg.DataDir)
		if dbPath == "" {
			return nil
		}
	}

	l, err := geoip.New(dbPath, asnPath)
	if err != nil {
		log.Printf("WARNING: failed to open GeoIP database at %s: %s", dbPath, err)
		return nil
	}
	log.Printf("GeoIP: database loaded from %s", dbPath)
	geoipCache.lookup = l
	return l
}

// invalidateGeoIPLookup is called after `geoip install` completes, so the
// next lookup notices the freshly-downloaded database immediately instead of
// waiting for whatever triggered the previous failed resolution to retry.
func invalidateGeoIPLookup() {
	geoipCache.mu.Lock()
	defer geoipCache.mu.Unlock()
	geoipCache.lookup = nil
}

// writeCLIError maps a bridge failure onto an HTTP response.
func writeCLIError(w http.ResponseWriter, code string, err error) {
	if errors.Is(err, mtproxylctl.ErrDisabled) {
		writeError(w, http.StatusServiceUnavailable, "mtproxyl_disabled",
			"Интеграция с MTProxyL отключена в конфигурации панели")
		return
	}
	writeError(w, http.StatusBadGateway, code, err.Error())
}

// ConfigEditTarget says how the panel should edit the engine's configuration
// and which file that is.
type ConfigEditTarget struct {
	// Mode is "api" or "file".
	Mode string
	// Path is the file to edit in file mode; empty in api mode.
	Path string
	// ForcedByMode is set when reanimator mode overrode the configured value,
	// so the UI can explain why it is not editing through the API.
	ForcedByMode bool
	// Reanimator marks the file as the foreign target's: read and written through
	// MTProxyL, since the panel is unprivileged and the config is not its own.
	Reanimator bool
}

// resolveConfigEditTarget picks between editing the engine's config file and
// patching it through the API. In reanimator the file always wins: the API
// reports the *effective* config, freezing today's defaults into a foreign one.
func resolveConfigEditTarget(ctx context.Context, cfg config.TelemtConfig, c *mtproxylctl.Client) (ConfigEditTarget, error) {
	configured := ConfigEditTarget{Mode: cfg.EffectiveConfigEditMode()}
	if configured.Mode == "file" {
		configured.Path = cfg.ConfigPath
	}
	if c == nil || !c.Enabled() {
		return configured, nil
	}
	st, err := c.GetMode(ctx)
	if err != nil {
		return ConfigEditTarget{}, err
	}
	if st == nil || !st.Mode.Valid() || st.IsMtdd() || st.ToolsOnly {
		return ConfigEditTarget{}, errors.New("текущий режим не позволяет открыть конфиг Telemt")
	}
	if st.Mode != mtproxylctl.ModeReanimator {
		return configured, nil
	}
	path := st.EngineConfig
	if path == "" {
		path = st.DetectedConfig
	}
	if path == "" {
		return ConfigEditTarget{}, errors.New("конфиг цели не найден, выполните mtproxyl detect")
	}
	return ConfigEditTarget{
		Mode:         "file",
		Path:         path,
		ForcedByMode: cfg.EffectiveConfigEditMode() != "file",
		Reanimator:   true,
	}, nil
}
