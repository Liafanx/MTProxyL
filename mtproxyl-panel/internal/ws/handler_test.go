package ws

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/Liafanx/mtproxyl-panel/internal/auth"
	"github.com/gorilla/websocket"
)

func connect(t *testing.T, h http.Handler, headers http.Header) *websocket.Conn {
	t.Helper()
	s := httptest.NewServer(h)
	t.Cleanup(s.Close)
	c, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(s.URL, "http"), headers)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = c.Close() })
	return c
}

func subscribe(t *testing.T, c *websocket.Conn, eps ...string) {
	t.Helper()
	if err := c.WriteJSON(ClientMessage{Type: "subscribe", Endpoints: eps, Interval: 2}); err != nil {
		t.Fatal(err)
	}
}

func TestPollStopsWithSubscriber(t *testing.T) {
	for _, action := range []string{"close", "change", "unsubscribe"} {
		t.Run(action, func(t *testing.T) {
			ctxs := make(chan context.Context, 4)
			release := make(chan struct{})
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path == "/v1/slow" {
					ctxs <- r.Context()
					select {
					case <-r.Context().Done():
						return
					case <-release:
					}
				}
				_, _ = w.Write([]byte(`{"ok":true,"data":{"count":9007199254740993}}`))
			}))
			defer srv.Close()
			defer close(release)
			c := connect(t, NewHandler(srv.URL, ""), nil)
			subscribe(t, c, "/v1/slow", "/v1/slow")
			var first context.Context
			select {
			case first = <-ctxs:
			case <-time.After(2 * time.Second):
				t.Fatal("no upstream request")
			}
			switch action {
			case "close":
				_ = c.Close()
			case "change":
				subscribe(t, c, "/v1/next")
			case "unsubscribe":
				subscribe(t, c)
			}
			select {
			case <-ctxs:
				t.Fatal("duplicate subscription started two fetches")
			case <-first.Done():
			case <-time.After(time.Second):
				t.Fatal("upstream request survived subscriber")
			}
			if action == "change" {
				_ = c.SetReadDeadline(time.Now().Add(time.Second))
				var msg struct {
					Endpoint string
					Data     json.RawMessage
				}
				if err := c.ReadJSON(&msg); err != nil {
					t.Fatal(err)
				}
				if msg.Endpoint != "/v1/next" || !strings.Contains(string(msg.Data), "9007199254740993") {
					t.Fatalf("stale or rounded result: %+v %s", msg, msg.Data)
				}
			}
		})
	}
}

func TestCloseCancelsSinglePoll(t *testing.T) {
	start := make(chan struct{})
	release := make(chan struct{})
	stopped := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		close(start)
		select {
		case <-r.Context().Done():
			close(stopped)
		case <-release:
		}
	}))
	defer srv.Close()
	defer close(release)
	c := connect(t, NewHandler(srv.URL, ""), nil)
	subscribe(t, c, "/v1/stats/summary")
	select {
	case <-start:
	case <-time.After(time.Second):
		t.Fatal("no fetch")
	}
	_ = c.Close()
	select {
	case <-stopped:
	case <-time.After(time.Second):
		t.Fatal("fetch kept running after ws close")
	}
}

func TestSocketLifetimeLimitedBySession(t *testing.T) {
	key := []byte(t.Name())
	token, err := auth.GenerateToken("demo", key, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	c := connect(t, auth.RequireAuth(key, NewHandler("http://127.0.0.1:1", "")), http.Header{"Cookie": {"session=" + token}})
	_ = c.SetReadDeadline(time.Now().Add(3500 * time.Millisecond))
	if _, _, err = c.ReadMessage(); err == nil || strings.Contains(err.Error(), "timeout") {
		t.Fatalf("session expired but socket stayed open: %v", err)
	}
}
