package telemt_config

import "testing"

func TestRemoveIntegerUnderscoresPreservesStringsAndKeys(t *testing.T) {
	in := `[auth]
username = "user1_2"
jwt_secret = "abc1_2def3_4"
literal_key = 'raw5_6value'
base_path = "/panel_1_2"
# comment 9_999 stays

[general]
port = 8_443
limit = 1_000_000
arr = [1_000, "2_000", '3_000', 4_500]
user1_2 = "deadbeef1_2"
`
	want := `[auth]
username = "user1_2"
jwt_secret = "abc1_2def3_4"
literal_key = 'raw5_6value'
base_path = "/panel_1_2"
# comment 9_999 stays

[general]
port = 8443
limit = 1000000
arr = [1000, "2_000", '3_000', 4500]
user1_2 = "deadbeef1_2"
`
	got := removeIntegerUnderscores(in)
	if got != want {
		t.Fatalf("mismatch:\ngot:\n%s\nwant:\n%s", got, want)
	}
}
