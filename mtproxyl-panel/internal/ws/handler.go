package ws

import (
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"github.com/Liafanx/mtproxyl-panel/internal/wsorigin"
)

var upgrader = websocket.Upgrader{
	CheckOrigin: wsorigin.Allowed,
}

// ClientMessage is sent by the browser to subscribe to endpoints.
type ClientMessage struct {
	Type      string   `json:"type"`                // "subscribe"
	Endpoints []string `json:"endpoints,omitempty"` // e.g. ["/v1/health", "/v1/stats/summary"]
	Interval  int      `json:"interval,omitempty"`  // poll interval in seconds (default 5)
}

// ServerMessage is pushed to the browser with fresh data.
type ServerMessage struct {
	Type      string      `json:"type"` // "data" or "error"
	Endpoint  string      `json:"endpoint"`
	Data      interface{} `json:"data,omitempty"`
	Error     string      `json:"error,omitempty"`
	Timestamp int64       `json:"timestamp"`
}

// Handler manages WebSocket connections. It polls Telemt API server-side
// and pushes results to the connected client.
type Handler struct {
	telemtURL  string
	authHeader string
	client     *http.Client
}

const maxWSResponseBytes = 4 << 20 // 4 MiB

func validSubscribeEndpoint(telemtURL, endpoint string) bool {
	if !strings.HasPrefix(endpoint, "/v1/") || len(endpoint) > 512 {
		return false
	}
	if strings.ContainsAny(endpoint, "@\\ \t\r\n\x00#") || strings.Contains(endpoint, "..") {
		return false
	}
	base, err := url.Parse(telemtURL)
	if err != nil || base.Host == "" {
		return false
	}
	full, err := url.Parse(strings.TrimRight(telemtURL, "/") + endpoint)
	if err != nil {
		return false
	}
	return full.Scheme == base.Scheme && full.Host == base.Host && strings.HasPrefix(full.Path, "/v1/")
}

func NewHandler(telemtURL, authHeader string) *Handler {
	return &Handler{
		telemtURL:  strings.TrimRight(telemtURL, "/"),
		authHeader: authHeader,
		client: &http.Client{
			Timeout: 10 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
	}
}

// WrapTransport puts wrap around the polling client's transport; the mtdd
// shim answers subscriptions itself through it. Call before serving.
func (h *Handler) WrapTransport(wrap func(http.RoundTripper) http.RoundTripper) {
	h.client.Transport = wrap(h.client.Transport)
}

func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	conn, err := upgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("ws upgrade error: %v", err)
		return
	}
	defer conn.Close()
	conn.SetReadLimit(64 << 10)
	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	stop := context.AfterFunc(ctx, func() { _ = conn.Close() })
	defer stop()

	type subscription struct {
		stop     context.CancelFunc
		interval time.Duration
	}
	active := make(map[string]subscription)
	var writer sync.Mutex
	go func() {
		ticker := time.NewTicker(20 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				writer.Lock()
				if ctx.Err() == nil {
					if err := conn.WriteControl(websocket.PingMessage, nil, time.Now().Add(10*time.Second)); err != nil {
						cancel()
					}
				}
				writer.Unlock()
			}
		}
	}()
	poll := func(sub context.Context, endpoint string, interval time.Duration) {
		send := func(msg ServerMessage) {
			writer.Lock()
			defer writer.Unlock()
			if sub.Err() != nil {
				return
			}
			msg.Timestamp = time.Now().UnixMilli()
			_ = conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
			if err := conn.WriteJSON(msg); err != nil {
				cancel()
			}
		}
		for sub.Err() == nil {
			h.fetchAndSend(sub, endpoint, send)
			select {
			case <-sub.Done():
				return
			case <-time.After(interval):
			}
		}
	}

	for {
		_, raw, err := conn.ReadMessage()
		if err != nil {
			return
		}
		var msg ClientMessage
		if json.Unmarshal(raw, &msg) != nil || msg.Type != "subscribe" {
			continue
		}
		interval := time.Duration(msg.Interval) * time.Second
		if msg.Interval < 2 {
			interval = 5 * time.Second
		}
		if msg.Interval > 60 {
			interval = 60 * time.Second
		}
		wanted := make(map[string]bool)
		for _, ep := range msg.Endpoints {
			if validSubscribeEndpoint(h.telemtURL, ep) {
				wanted[ep] = true
			}
		}
		// Сохраняем неизменившиеся подписки, остальные сразу прерывают HTTP.
		if len(wanted) > 64 {
			return
		}
		for ep, sub := range active {
			if !wanted[ep] || sub.interval != interval {
				sub.stop()
				delete(active, ep)
			}
		}
		for ep := range wanted {
			if _, ok := active[ep]; ok {
				continue
			}
			sub, stopPoll := context.WithCancel(ctx)
			active[ep] = subscription{stopPoll, interval}
			go poll(sub, ep, interval)
		}
	}
}

func (h *Handler) fetchAndSend(ctx context.Context, endpoint string, send func(ServerMessage)) {
	if !validSubscribeEndpoint(h.telemtURL, endpoint) {
		send(ServerMessage{Type: "error", Endpoint: endpoint, Error: "invalid endpoint"})
		return
	}
	req, err := http.NewRequestWithContext(ctx, "GET", h.telemtURL+endpoint, nil)
	if err != nil {
		send(ServerMessage{Type: "error", Endpoint: endpoint, Error: err.Error()})
		return
	}
	if h.authHeader != "" {
		req.Header.Set("Authorization", h.authHeader)
	}

	resp, err := h.client.Do(req)
	if err != nil {
		// Обычная причина — движок перезапускается: несколько секунд он не
		// отвечает, и пользователь видит эту строку сразу после кнопки
		// «Перезапустить». Пишем так, чтобы это не выглядело поломкой.
		send(ServerMessage{Type: "error", Endpoint: endpoint,
			Error: "Движок telemt не отвечает — возможно, он перезапускается"})
		return
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, maxWSResponseBytes))
	if err != nil {
		send(ServerMessage{Type: "error", Endpoint: endpoint, Error: err.Error()})
		return
	}

	// Parse the Telemt response envelope { ok, data, error: {code, message} }
	var envelope struct {
		OK   bool            `json:"ok"`
		Data json.RawMessage `json:"data"`
		Err  *struct {
			Code    string `json:"code"`
			Message string `json:"message"`
		} `json:"error"`
	}
	if err := json.Unmarshal(body, &envelope); err != nil {
		send(ServerMessage{Type: "error", Endpoint: endpoint, Error: "invalid response"})
		return
	}

	if !envelope.OK {
		errMsg := "telemt returned error"
		if envelope.Err != nil {
			switch {
			case envelope.Err.Code != "" && envelope.Err.Message != "":
				errMsg = envelope.Err.Code + ": " + envelope.Err.Message
			case envelope.Err.Message != "":
				errMsg = envelope.Err.Message
			case envelope.Err.Code != "":
				errMsg = envelope.Err.Code
			}
		}
		send(ServerMessage{Type: "error", Endpoint: endpoint, Error: errMsg})
		return
	}

	// Передаём JSON без преобразования больших счётчиков в float64.
	send(ServerMessage{Type: "data", Endpoint: endpoint, Data: envelope.Data})
}
