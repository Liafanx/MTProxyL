package github

import "testing"

func TestValidateTag(t *testing.T) {
	good := []string{"v1.9.0", "mtproxyl-panel-v1.5.1", "3.5.16", "v1.0.0-rc.1+build2"}
	for _, tag := range good {
		if err := ValidateTag(tag); err != nil {
			t.Errorf("ValidateTag(%q) unexpected err: %v", tag, err)
		}
	}
	bad := []string{
		"",
		"../../../../attacker/repo/releases/tags/v1",
		"v1/../v2",
		"v1/v2",
		"v1?foo=bar",
		"v1#frag",
		"-v1",
		".hidden",
	}
	for _, tag := range bad {
		if err := ValidateTag(tag); err == nil {
			t.Errorf("ValidateTag(%q) expected error, got nil", tag)
		}
	}
}
