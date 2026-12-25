package ws

import "testing"

func TestValidSubscribeEndpoint(t *testing.T) {
	base := "http://127.0.0.1:9091"
	good := []string{"/v1/health", "/v1/stats/summary", "/v1/users?limit=100"}
	for _, ep := range good {
		if !validSubscribeEndpoint(base, ep) {
			t.Errorf("validSubscribeEndpoint(%q) = false, want true", ep)
		}
	}
	bad := []string{
		"",
		"@169.254.169.254/latest/meta-data/",
		"@attacker.example/leak",
		"/v1/../admin",
		"/v1/health@attacker.example",
		"//attacker.example/v1/health",
		"/health",
		"/v1/health\r\nX-Injected: 1",
	}
	for _, ep := range bad {
		if validSubscribeEndpoint(base, ep) {
			t.Errorf("validSubscribeEndpoint(%q) = true, want false", ep)
		}
	}
}
