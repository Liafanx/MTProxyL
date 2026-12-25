package logs

import (
	"context"
	"net"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

type fakeSource struct {
	calls            atomic.Int32
	started, stopped chan struct{}
}

func (f *fakeSource) Name() string { return "test" }
func (f *fakeSource) Tail(context.Context, int, LogOptions) ([]string, error) {
	return []string{"example"}, nil
}
func (f *fakeSource) Stream(ctx context.Context, _ LogOptions) (<-chan string, error) {
	lines := make(chan string)
	go func() { close(f.started); <-ctx.Done(); close(lines); close(f.stopped) }()
	return lines, nil
}

func TestLogStreamUsesOneSourceAndStopsOnExpiry(t *testing.T) {
	f := &fakeSource{started: make(chan struct{}), stopped: make(chan struct{})}
	h := NewDynamicWsHandler(func() (LogSource, error) { f.calls.Add(1); return f, nil }, 2)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	s := httptest.NewUnstartedServer(h)
	s.Config.BaseContext = func(net.Listener) context.Context { return ctx }
	s.Start()
	defer s.Close()
	c, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(s.URL, "http"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if err = c.WriteJSON(ClientMsg{Action: "start"}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-f.started:
	case <-time.After(2 * time.Second):
		t.Fatal("not started")
	}
	if n := f.calls.Load(); n != 1 {
		t.Errorf("source resolved %d times per start", n)
	}
	cancel()
	select {
	case <-f.stopped:
	case <-time.After(time.Second):
		t.Error("log stream outlived session")
	}
}

func TestWsHandlerSendsPing(t *testing.T) {
	old := wsPingInterval
	wsPingInterval = 40 * time.Millisecond
	t.Cleanup(func() { wsPingInterval = old })

	f := &fakeSource{started: make(chan struct{}), stopped: make(chan struct{})}
	h := NewWsHandler(f, 2)
	s := httptest.NewServer(h)
	defer s.Close()

	c, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(s.URL, "http"), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()

	pinged := make(chan struct{}, 1)
	c.SetPingHandler(func(appData string) error {
		select {
		case pinged <- struct{}{}:
		default:
		}
		return c.WriteControl(websocket.PongMessage, []byte(appData), time.Now().Add(time.Second))
	})
	go func() {
		for {
			if _, _, err := c.ReadMessage(); err != nil {
				return
			}
		}
	}()

	select {
	case <-pinged:
	case <-time.After(2 * time.Second):
		t.Fatal("expected websocket ping frame on idle log stream")
	}
}
