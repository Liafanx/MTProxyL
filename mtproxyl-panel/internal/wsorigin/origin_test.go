package wsorigin

import (
	"net/http/httptest"
	"testing"
)

func TestAllowed(t *testing.T) {
	cases := []struct {
		origin, host, fwd, remote string
		want                      bool
	}{
		{"", "a.example", "", "198.51.100.1:1234", true},
		{"https://a.example", "a.example", "", "198.51.100.1:1234", true},
		{"https://a.example:8443", "127.0.0.1:8080", "a.example", "127.0.0.1:54321", true},
		{"https://A.example:8443", "a.example:8443", "", "198.51.100.1:1234", true},
		{"http://127.0.0.1:8080", "127.0.0.1:8080", "", "127.0.0.1:54321", true},
		{"http://[::1]:8080", "[::1]:8080", "", "[::1]:54321", true},
		{"https://a.example.evil.com", "a.example", "", "198.51.100.1:1234", false},
		{"https://evil.com", "a.example", "", "198.51.100.1:1234", false},
		// Из локального обратного прокси X-Forwarded-Host перекрывает Host.
		{"https://evil.com", "evil.com", "a.example", "127.0.0.1:54321", false},
		// От внешнего клиента поддельный X-Forwarded-Host игнорируется.
		{"https://evil.com", "a.example", "evil.com", "198.51.100.1:1234", false},
		{"null", "a.example", "", "198.51.100.1:1234", false},
	}
	for _, c := range cases {
		r := httptest.NewRequest("GET", "/ws", nil)
		r.Host = c.host
		r.RemoteAddr = c.remote
		if c.origin != "" {
			r.Header.Set("Origin", c.origin)
		}
		if c.fwd != "" {
			r.Header.Set("X-Forwarded-Host", c.fwd)
		}
		if got := Allowed(r); got != c.want {
			t.Errorf("origin %q host %q fwd %q remote %q: %v, want %v", c.origin, c.host, c.fwd, c.remote, got, c.want)
		}
	}
}
