package panel_updater

import (
	"sync"
	"sync/atomic"
	"testing"
)

// Воспроизводим промежуток между проверкой статуса и стартом фоновой загрузки.
func TestOneUpdateAtATime(t *testing.T) {
	for _, initial := range []Phase{PhaseIdle, PhaseError, PhaseDone} {
		u := &Updater{status: Status{Phase: initial}}
		var wg sync.WaitGroup
		var started atomic.Int32
		for range 24 {
			wg.Go(func() {
				if u.reserveUpdate() == nil {
					started.Add(1)
				}
			})
		}
		wg.Wait()
		if n := started.Load(); n != 1 || u.GetStatus().Phase != PhaseChecking {
			t.Errorf("from %s: accepted %d requests, phase %s", initial, n, u.GetStatus().Phase)
		}
	}
}
