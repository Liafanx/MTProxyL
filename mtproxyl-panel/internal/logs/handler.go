package logs

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"github.com/Liafanx/mtproxyl-panel/internal/wsorigin"
)

var wsUpgrader = websocket.Upgrader{
	CheckOrigin: wsorigin.Allowed,
}

var wsPingInterval = 20 * time.Second

// ClientMsg is a message from the client.
type ClientMsg struct {
	Action string `json:"action"` // "start", "stop", "history"
	Lines  int    `json:"lines"`
	Since  string `json:"since"`
}

// ServerMsg is a message to the client.
type ServerMsg struct {
	Type      string   `json:"type"`            // "line", "history", "status", "error"
	Data      string   `json:"data,omitempty"`  // single line
	Lines     []string `json:"lines,omitempty"` // history lines
	Count     int      `json:"count,omitempty"` // history count
	Streaming bool     `json:"streaming,omitempty"`
	Message   string   `json:"message,omitempty"` // error message
	Timestamp int64    `json:"timestamp"`
}

// WsHandler handles WebSocket connections for log streaming.
type WsHandler struct {
	source LogSource
	// resolve, when set, picks the source per connection instead of using the
	// fixed one. Which engine's logs are the right ones depends on MTProxyL's
	// current mode, and that changes while the panel runs.
	resolve func() (LogSource, error)

	mu       sync.Mutex
	perUser  map[string]int // per-user connection count
	maxConns int            // max connections per user
}

// NewWsHandler creates a new WebSocket handler for logs.
func NewWsHandler(source LogSource, maxConnsPerUser int) *WsHandler {
	if maxConnsPerUser <= 0 {
		maxConnsPerUser = 2
	}
	return &WsHandler{source: source, perUser: make(map[string]int), maxConns: maxConnsPerUser}
}

// NewDynamicWsHandler resolves the log source on every connection.
func NewDynamicWsHandler(resolve func() (LogSource, error), maxConnsPerUser int) *WsHandler {
	if maxConnsPerUser <= 0 {
		maxConnsPerUser = 2
	}
	return &WsHandler{resolve: resolve, perUser: make(map[string]int), maxConns: maxConnsPerUser}
}

// currentSource returns the source this connection should read from.
func (h *WsHandler) currentSource() (LogSource, error) {
	if h.resolve != nil {
		return h.resolve()
	}
	if h.source == nil {
		return nil, fmt.Errorf("источник логов не настроен")
	}
	return h.source, nil
}

func (h *WsHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// Username is set by RequireAuth middleware
	user := r.Header.Get("X-Auth-User")

	h.mu.Lock()
	if h.perUser[user] >= h.maxConns {
		h.mu.Unlock()
		http.Error(w, "too many log connections", http.StatusTooManyRequests)
		return
	}
	h.perUser[user]++
	h.mu.Unlock()

	defer func() {
		h.mu.Lock()
		h.perUser[user]--
		if h.perUser[user] <= 0 {
			delete(h.perUser, user)
		}
		h.mu.Unlock()
	}()

	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("logs ws upgrade: %v", err)
		return
	}
	defer conn.Close()

	// Connection-scoped context
	connCtx, connCancel := context.WithCancel(r.Context())
	defer connCancel()
	closeOnDone := context.AfterFunc(connCtx, func() { _ = conn.Close() })
	defer closeOnDone()
	conn.SetReadLimit(64 << 10)

	var (
		mu        sync.Mutex
		streamMu  sync.Mutex
		cancel    context.CancelFunc
		streaming bool
		streamSeq int64
	)

	send := func(msg ServerMsg) {
		mu.Lock()
		defer mu.Unlock()
		if connCtx.Err() != nil {
			return
		}
		msg.Timestamp = time.Now().UnixMilli()
		conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
		if err := conn.WriteJSON(msg); err != nil {
			connCancel()
		}
	}

	stopStream := func() {
		streamMu.Lock()
		defer streamMu.Unlock()
		if cancel != nil {
			cancel()
			cancel = nil
		}
		streaming = false
		streamSeq++
	}

	defer stopStream()

	// Поддерживаем тихое WebSocket-соединение живым через reverse proxy и masking relay.
	go func() {
		ticker := time.NewTicker(wsPingInterval)
		defer ticker.Stop()
		for {
			select {
			case <-connCtx.Done():
				return
			case <-ticker.C:
				mu.Lock()
				if connCtx.Err() == nil {
					if err := conn.WriteControl(websocket.PingMessage, nil, time.Now().Add(10*time.Second)); err != nil {
						connCancel()
					}
				}
				mu.Unlock()
			}
		}
	}()

	// Разрыв соединения отменяет и ещё загружаемую историю.
	messages := make(chan []byte, 4)
	go func() {
		defer connCancel()
		defer close(messages)
		for {
			_, raw, err := conn.ReadMessage()
			if err != nil {
				return
			}
			select {
			case messages <- raw:
			case <-connCtx.Done():
				return
			}
		}
	}()
	for raw := range messages {
		if connCtx.Err() != nil {
			return
		}
		var msg ClientMsg
		if err := json.Unmarshal(raw, &msg); err != nil {
			send(ServerMsg{Type: "error", Message: "invalid message"})
			continue
		}

		switch msg.Action {
		case "start":
			stopStream()

			if msg.Lines == 0 {
				msg.Lines = 200
			}
			lines := ClampLines(msg.Lines)
			opts := LogOptions{Since: NormalizeSince(msg.Since)}

			// Send history first
			var history []string
			src, err := h.currentSource()
			if err == nil {
				tailCtx, stop := context.WithTimeout(connCtx, 30*time.Second)
				history, err = src.Tail(tailCtx, lines, opts)
				stop()
			}
			if err != nil {
				send(ServerMsg{Type: "error", Message: err.Error()})
				continue
			}
			send(ServerMsg{Type: "history", Lines: history, Count: len(history)})

			// Start streaming
			ctx, c := context.WithCancel(connCtx)
			streamMu.Lock()
			streamSeq++
			thisStream := streamSeq
			cancel = c
			streaming = true
			streamMu.Unlock()

			ch, err := src.Stream(ctx, opts)
			if err != nil {
				c()
				streamMu.Lock()
				streamSeq++
				if thisStream == streamSeq-1 {
					cancel = nil
					streaming = false
				}
				streamMu.Unlock()
				send(ServerMsg{Type: "error", Message: err.Error()})
				continue
			}

			send(ServerMsg{Type: "status", Streaming: true})

			go func() {
				defer c()
				for line := range ch {
					if ctx.Err() != nil {
						return
					}
					send(ServerMsg{Type: "line", Data: line})
				}
				// Channel closed — process exited unexpectedly or context cancelled
				streamMu.Lock()
				if thisStream != streamSeq || connCtx.Err() != nil {
					streamMu.Unlock()
					return
				}
				wasStreaming := streaming
				streaming = false
				cancel = nil
				streamMu.Unlock()
				if wasStreaming {
					send(ServerMsg{Type: "error", Message: "Log stream ended unexpectedly"})
					send(ServerMsg{Type: "status", Streaming: false})
				}
			}()

		case "stop":
			stopStream()
			send(ServerMsg{Type: "status", Streaming: false})

		case "history":
			streamMu.Lock()
			isStreaming := streaming
			streamMu.Unlock()
			if isStreaming {
				send(ServerMsg{Type: "error", Message: "Cannot fetch history while streaming. Stop the stream first."})
				continue
			}

			if msg.Lines == 0 {
				msg.Lines = 200
			}
			lines := ClampLines(msg.Lines)
			opts := LogOptions{Since: NormalizeSince(msg.Since)}
			var history []string
			src, err := h.currentSource()
			if err == nil {
				tailCtx, stop := context.WithTimeout(connCtx, 30*time.Second)
				history, err = src.Tail(tailCtx, lines, opts)
				stop()
			}
			if err != nil {
				send(ServerMsg{Type: "error", Message: err.Error()})
				continue
			}
			send(ServerMsg{Type: "history", Lines: history, Count: len(history)})

		default:
			send(ServerMsg{Type: "error", Message: "unknown action: " + msg.Action})
		}
	}
}
