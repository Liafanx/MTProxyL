package mtproxylctl

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/Liafanx/mtproxyl-panel/internal/config"
)

func readFixture(t *testing.T, body string) (*Client, string) {
	t.Helper()
	dir := t.TempDir()
	script := filepath.Join(dir, "mtproxyl.sh")
	if err := os.WriteFile(script, []byte("#!/bin/sh\ncd \"$(dirname \"$0\")\" || exit 1\necho start >>calls\n"+body+"\necho end >> calls\n"), 0700); err != nil {
		t.Fatal(err)
	}
	return New(config.MtproxylConfig{Enabled: true, ScriptPath: script, InstallDir: dir, CommandTimeout: "4s"}), dir
}

func readCount(dir string) int {
	b, _ := os.ReadFile(dir + "/calls")
	return strings.Count(string(b), "start")
}

func waitStart(t *testing.T, dir string) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for readCount(dir) < 1 {
		if time.Now().After(deadline) {
			t.Fatal("CLI did not start")
		}
		time.Sleep(time.Millisecond)
	}
}

func TestSharedReadSurvivesFirstCancellation(t *testing.T) {
	c, dir := readFixture(t, `sleep .25; echo '{"mode":"manager"}'`)
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	first := make(chan error, 1)
	go func() { _, err := c.GetMode(ctx); first <- err }()
	waitStart(t, dir)
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Go(func() {
			m, err := c.GetMode(t.Context())
			if err != nil || m.Mode != ModeManager {
				t.Errorf("other reader: %v %v", m, err)
			}
		})
	}
	time.Sleep(60 * time.Millisecond)
	cancel()
	if err := <-first; !errors.Is(err, context.Canceled) {
		t.Errorf("leader should get cancellation, got %v", err)
	}
	wg.Wait()
	if n := readCount(dir); n != 1 {
		t.Errorf("%d CLI processes for one read", n)
	}
}

func TestReadFilesInvalidationAndFailure(t *testing.T) {
	c, dir := readFixture(t, `cat settings.conf`)
	set := func(text string) {
		if err := os.WriteFile(dir+"/new", []byte(text), 0600); err != nil {
			t.Fatal(err)
		}
		if err := os.Rename(dir+"/new", dir+"/settings.conf"); err != nil {
			t.Fatal(err)
		}
	}
	set(`{"mode":"manager","engine_kind":"telemt"}`)
	for i := 0; i < 2; i++ {
		if m, err := c.GetMode(t.Context()); err != nil || m.IsMtdd() {
			t.Fatalf("mode %v %v", m, err)
		}
	}
	if readCount(dir) != 1 {
		t.Error("did not reuse the fresh mode")
	}
	set(`{"mode":"manager","engine_kind":"mtdd"}`)
	if m, err := c.GetMode(t.Context()); err != nil || !m.IsMtdd() {
		t.Fatalf("stale engine: %v %v", m, err)
	}
	set("{broken")
	n := readCount(dir)
	for i := 0; i < 2; i++ {
		if _, err := c.GetMode(t.Context()); err == nil {
			t.Fatal("stale success after CLI edit")
		}
	}
	if readCount(dir) != n+2 {
		t.Fatal("cached parse error")
	}
}

func TestReadConcurrency(t *testing.T) {
	c, dir := readFixture(t, `sleep .15; case "$1" in settings) echo '[]';; mode) echo '{"mode":"manager"}';; *) echo '{}';; esac`)
	var wg sync.WaitGroup
	for i := 0; i < 3; i++ {
		wg.Go(func() { _, _ = c.GetMode(t.Context()) })
		wg.Go(func() { _, _ = c.Settings(t.Context()) })
		wg.Go(func() { _, _ = c.WebStatus(t.Context()) })
		wg.Go(func() { _, _ = c.SelfmaskStatus(t.Context()) })
		wg.Go(func() { _, _ = c.Traffic(t.Context()) })
	}
	wg.Wait()
	log, _ := os.ReadFile(dir + "/calls")
	live, peak := 0, 0
	for _, line := range strings.Fields(string(log)) {
		if line == "start" {
			live++
			peak = max(peak, live)
		} else {
			live--
		}
	}
	if peak > 2 || live != 0 || readCount(dir) != 5 {
		t.Fatalf("peak=%d live=%d calls=%d", peak, live, readCount(dir))
	}
}

func TestLastReaderCancelsTree(t *testing.T) {
	c, dir := readFixture(t, `(sleep .55; touch survived)&
echo '{"mode":"manager","private":"test-only"}'
wait`)
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	done := make(chan error, 1)
	go func() { _, err := c.GetMode(ctx); done <- err }()
	waitStart(t, dir)
	time.Sleep(40 * time.Millisecond)
	cancel()
	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) || strings.Contains(err.Error(), "test-only") {
			t.Fatalf("unexpected error %v", err)
		}
	case <-time.After(400 * time.Millisecond):
		t.Error("pipe held by surviving child")
	}
	time.Sleep(650 * time.Millisecond)
	if _, err := os.Stat(dir + "/survived"); !os.IsNotExist(err) {
		t.Error("CLI grandchild outlived last reader")
	}
}

func TestNoStaleWaiter(t *testing.T) {
	var count atomic.Int32
	gate := make(chan struct{})
	begin := make(chan struct{})
	c := &SnapCache[int32]{Load: func(ctx context.Context) (int32, error) {
		n := count.Add(1)
		if n == 1 {
			close(begin)
			<-gate
		}
		return n, nil
	}}
	waiter := make(chan int32, 1)
	go func() { v, _ := c.Get(t.Context()); waiter <- v }()
	<-begin
	c.Invalidate()
	close(gate)
	if n := <-waiter; n != 2 {
		t.Errorf("load started before invalidation returned %d", n)
	}
}

func TestWatchedRefreshFailsClosed(t *testing.T) {
	file := filepath.Join(t.TempDir(), "settings.conf")
	var count atomic.Int32
	c := &SnapCache[int]{Watch: []string{file}, Load: func(context.Context) (int, error) {
		if count.Add(1) == 1 {
			return 7, nil
		}
		return 0, errors.New("CLI failed")
	}}
	if v, e := c.Get(t.Context()); e != nil || v != 7 {
		t.Fatalf("first %d %v", v, e)
	}
	if err := os.WriteFile(file, []byte("new"), 0600); err != nil {
		t.Fatal(err)
	}
	if v, e := c.Get(t.Context()); e == nil {
		t.Fatalf("stale value %d after failed refresh", v)
	}
}
