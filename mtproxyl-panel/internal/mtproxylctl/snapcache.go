package mtproxylctl

import (
	"context"
	"fmt"
	"os"
	"strings"
	"sync"
	"syscall"
	"time"
)

// SnapCache объединяет одновременные чтения. После правки файлов или
// Invalidate все ожидающие получают новый снимок, даже если загрузка уже шла.
type SnapCache[T any] struct {
	Load    func(context.Context) (T, error)
	Watch   []string
	Fresh   time.Duration
	Timeout time.Duration
	// Strict ждёт новые данные по истечении Fresh. Для счётчиков допустимо фоновое обновление.
	Strict bool
	Keep   func(T) bool

	mu     sync.Mutex
	have   bool
	val    T
	at     time.Time
	sig    string
	gen    uint64
	flight *readCall[T]
}

type largeReadKey struct{}

type readCall[T any] struct {
	done       chan struct{}
	cancel     context.CancelFunc
	gen        uint64
	waiters    int
	background bool
	sig        string
	val        T
	err        error
}

// Get не привязывает общую работу к контексту первого клиента.
func (c *SnapCache[T]) Get(ctx context.Context) (T, error) {
	var zero T
	for {
		if err := ctx.Err(); err != nil {
			return zero, err
		}
		sig := c.signature()
		c.mu.Lock()
		if c.have && sig == c.sig {
			fresh := c.Fresh
			if fresh <= 0 {
				fresh = 10 * time.Second
			}
			expired := time.Since(c.at) >= fresh
			if !expired || !c.Strict {
				v := c.val
				if expired && c.flight == nil {
					c.startLocked(sig, true)
				}
				c.mu.Unlock()
				return v, nil
			}
		}
		f := c.flight
		if f == nil {
			f = c.startLocked(sig, false)
		}
		f.waiters++
		c.mu.Unlock()
		select {
		case <-ctx.Done():
			c.mu.Lock()
			f.waiters--
			if f == c.flight && !f.background && f.waiters == 0 {
				c.flight = nil
				f.cancel()
			}
			c.mu.Unlock()
			return zero, ctx.Err()
		case <-f.done:
		}
		if err := ctx.Err(); err != nil {
			return zero, err
		}
		current := c.signature()
		c.mu.Lock()
		valid := f.gen == c.gen && f.sig == sig && f.sig == current
		c.mu.Unlock()
		if valid {
			return f.val, f.err
		}
	}
}

// Put публикует результат записи без повторного запуска CLI.
func (c *SnapCache[T]) Put(v T) {
	sig := c.signature()
	c.mu.Lock()
	c.invalidateLocked()
	c.val, c.have, c.sig, c.at = v, true, sig, time.Now()
	c.mu.Unlock()
}

// Peek возвращает последний сохранённый результат без обновления.
func (c *SnapCache[T]) Peek() (T, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.val, c.have
}

func (c *SnapCache[T]) invalidateLocked() {
	var zero T
	c.have = false
	c.val = zero
	c.gen++
	if c.flight != nil {
		c.flight.cancel()
		c.flight = nil
	}
}

func (c *SnapCache[T]) Invalidate() {
	c.mu.Lock()
	c.invalidateLocked()
	c.mu.Unlock()
}

// Refresh пропускает готовый результат, но присоединяется к текущему запросу.
func (c *SnapCache[T]) Refresh(ctx context.Context) (T, error) {
	c.mu.Lock()
	c.have = false
	c.mu.Unlock()
	return c.Get(ctx)
}

func (c *SnapCache[T]) startLocked(sig string, background bool) *readCall[T] {
	timeout := c.Timeout
	if timeout <= 0 {
		timeout = 2 * time.Minute
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	f := &readCall[T]{done: make(chan struct{}), cancel: cancel, gen: c.gen, sig: sig, background: background}
	c.flight = f
	go func() {
		defer cancel()
		var large bool
		f.val, f.err = c.Load(context.WithValue(ctx, largeReadKey{}, &large))
		keep := !large && f.err == nil && ctx.Err() == nil && (c.Keep == nil || c.Keep(f.val))
		c.mu.Lock()
		if c.flight == f {
			c.have = keep
			if keep {
				c.val, c.at, c.sig = f.val, time.Now(), sig
			} else {
				var zero T
				c.val = zero
			}
			c.flight = nil
		}
		close(f.done)
		c.mu.Unlock()
	}()
	return f
}

// signature — время изменения, размер и inode отслеживаемых путей. Хватает
// права на stat: сами файлы API и панели читать не нужно.
func (c *SnapCache[T]) signature() string {
	var b strings.Builder
	for _, p := range c.Watch {
		st, err := os.Stat(p)
		if err != nil {
			b.WriteString(p + ":-;")
			continue
		}
		var ino uint64
		if s, ok := st.Sys().(*syscall.Stat_t); ok {
			ino = s.Ino
		}
		fmt.Fprintf(&b, "%s:%d:%d:%d;", p, st.ModTime().UnixNano(), st.Size(), ino)
	}
	return b.String()
}
