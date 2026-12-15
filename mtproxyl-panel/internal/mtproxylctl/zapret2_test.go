package mtproxylctl

import (
	"encoding/json"
	"slices"
	"testing"
)

func TestZapret2ChangeArgs(t *testing.T) {
	for _, tt := range []struct {
		change Zapret2Change
		want   []string
	}{
		{Zapret2Change{Action: "instance-add", Port: 9443, Profile: "v5"}, []string{"zapret2-instance", "add", "9443", "v5"}},
		{Zapret2Change{Action: "instance-start", Port: 9443}, []string{"zapret2-instance", "start", "9443"}},
		{Zapret2Change{Action: "instance-stop", Port: 9443}, []string{"zapret2-instance", "stop", "9443"}},
		{Zapret2Change{Action: "instance-remove", Port: 9443}, []string{"zapret2-instance", "remove", "9443"}},
		{Zapret2Change{Action: "profile", Profile: "v2"}, []string{"zapret2-v2", "on"}},
		{Zapret2Change{Action: "profile", Profile: "v1"}, []string{"zapret2-v2", "off"}},
		{Zapret2Change{Action: "settings", Win: 768, Len: 256, ReleaseAt: 1400}, []string{"zapret2-v2", "set", "768", "256", "1400"}},
		{Zapret2Change{Action: "ios", IOS: "exclude", MSS: 92}, []string{"zapret2-ios", "set", "exclude", "92"}},
		{Zapret2Change{Action: "ios", IOS: "bypass", MSS: 92}, []string{"zapret2-ios", "set", "bypass", "92"}},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 0, Chop: 92, OtherFragment: "off"}, []string{"zapret2-v3", "set", "500", "0", "92", "off"}},
		{Zapret2Change{Action: "ios", IOS: "split", MSS: 128}, []string{"zapret2-ios", "set", "split", "128"}},
		{Zapret2Change{Action: "ios", IOS: "normal", MSS: 92}, []string{"zapret2-ios", "set", "normal", "92"}},
		{Zapret2Change{Action: "ios", IOS: "off", MSS: 92}, []string{"zapret2-ios", "set", "normal", "92"}},
		{Zapret2Change{Action: "ios", IOS: "on", MSS: 92}, []string{"zapret2-ios", "set", "split", "92"}},
		{Zapret2Change{Action: "add", Entry: "192.0.2.7/24"}, []string{"zapret2-exclude", "add", "192.0.2.0/24"}},
		{Zapret2Change{Action: "remove", Entry: "192.0.2.7/32"}, []string{"zapret2-exclude", "remove", "192.0.2.7"}},
		{Zapret2Change{Action: "profile", Profile: "v3"}, []string{"zapret2-v3", "on"}},
		{Zapret2Change{Action: "profile", Profile: "v3.1"}, []string{"zapret2-v3.1", "on"}},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 512, Chop: 92}, []string{"zapret2-v3", "set", "500", "512", "92"}},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 2560, Chop: 92}, []string{"zapret2-v3", "set", "500", "2560", "92"}},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 55296, Chop: 92}, []string{"zapret2-v3", "set", "500", "55296", "92"}},
		{Zapret2Change{Action: "v3", Hold: 400, Total: 0, Chop: 0}, []string{"zapret2-v3", "set", "400", "0", "0"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 2560, Seg: 1280, Chop: 0, ShLimit: 2048, OtherFragment: "off", Nots: "badsum", Shortch: 0, InBytes: 4096, OutBytes: 8192,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 3, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 2, FbReset: 66000},
			[]string{"zapret2-v3.1", "set", "500", "2560", "1280", "0", "2048", "off", "badsum", "0", "4096", "8192", "1", "3", "5000", "2000", "120000", "1800", "3", "7100", "6100", "32000", "2", "66000"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 2560, Seg: 1280, Chop: 0, Shortch: 0, InBytes: 4096, OutBytes: 8192,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 3, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 2, FbReset: 66000},
			[]string{"zapret2-v3.1", "set", "500", "2560", "1280", "0", "2048", "off", "badsum", "0", "4096", "8192", "1", "3", "5000", "2000", "120000", "1800", "3", "7100", "6100", "32000", "2", "66000"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 2560, Seg: 1280, Chop: 92, ShLimit: 2048, OtherFragment: "off", Nots: "badsum", Shortch: 0, InBytes: 4096, OutBytes: 8192,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 3, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 2, FbReset: 66000},
			[]string{"zapret2-v3.1", "set", "500", "2560", "1280", "92", "2048", "off", "badsum", "0", "4096", "8192", "1", "3", "5000", "2000", "120000", "1800", "3", "7100", "6100", "32000", "2", "66000"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 2560, Seg: 1280, Chop: 92, ShLimit: 8192, OtherFragment: "on", Nots: "datanoack", Shortch: 0, InBytes: 12288, OutBytes: 12288,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 3, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 2, FbReset: 66000},
			[]string{"zapret2-v3.1", "set", "500", "2560", "1280", "92", "8192", "on", "datanoack", "0", "12288", "12288", "1", "3", "5000", "2000", "120000", "1800", "3", "7100", "6100", "32000", "2", "66000"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 0, Seg: 1280, Chop: 0, ShLimit: 2048, OtherFragment: "off", Nots: "badack", Shortch: 517, InBytes: 0, OutBytes: 0,
			Fb: 0, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 2, FbBwin: 7100, FbWin: 6100, FbMid: 0, FbBmid: 2, FbReset: 30000},
			[]string{"zapret2-v3.1", "set", "500", "0", "1280", "0", "2048", "off", "badack", "517", "0", "0", "0", "3", "5000", "2000", "120000", "1800", "2", "7100", "6100", "0", "2", "30000"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 0, Seg: 1280, Chop: 0, ShLimit: 8192, OtherFragment: "off", Nots: "badseq", Shortch: 517, InBytes: 0, OutBytes: 0,
			Fb: 0, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 2, FbBwin: 7100, FbWin: 6100, FbMid: 0, FbBmid: 2, FbReset: 30000},
			[]string{"zapret2-v3.1", "set", "500", "0", "1280", "0", "8192", "off", "badseq", "517", "0", "0", "0", "3", "5000", "2000", "120000", "1800", "2", "7100", "6100", "0", "2", "30000"}},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 511, Seg: 1280, Chop: 92, ShLimit: 2048, OtherFragment: "off", Nots: "badsum", Shortch: 0, InBytes: 4096, OutBytes: 8192,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 3, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 2, FbReset: 66000}, nil},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 2560, Seg: 1280, Chop: 92, ShLimit: 2048, OtherFragment: "off", Nots: "invalid", Shortch: 0, InBytes: 4096, OutBytes: 8192,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 3, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 2, FbReset: 66000}, nil},
		{Zapret2Change{Action: "v3.1", Hold: 500, Total: 2560, Seg: 1280, Chop: 92, ShLimit: 2048, OtherFragment: "off", Nots: "badsum", Shortch: 0, InBytes: 4096, OutBytes: 8192,
			Fb: 1, FbFail: 3, FbStall: 5000, FbGrace: 2000, FbFwin: 120000, FbTTL: 1800, FbBurst: 2, FbBwin: 7100, FbWin: 6100, FbMid: 32000, FbBmid: 3, FbReset: 66000}, nil},
		{Zapret2Change{Action: "status"}, nil},
		{Zapret2Change{Action: "profile", Profile: "v4"}, []string{"zapret2-v4", "on"}},
		{Zapret2Change{Action: "profile", Profile: "v5"}, []string{"zapret2-v5", "on"}},
		{Zapret2Change{Action: "profile", Profile: "v6"}, []string{"zapret2-v6", "on"}},
		{Zapret2Change{Action: "instance-add", Port: 9443, Profile: "v6"}, []string{"zapret2-instance", "add", "9443", "v6"}},
		{Zapret2Change{Action: "profile", Profile: "v7"}, nil},
		{Zapret2Change{Action: "v5", Burst: 3, BurstWindow: 7100, Window: 6100, IdleResetMid: 32000, BurstMid: 2, IdleReset: 66000, ShChop: 92, ShLimit: 8192, OtherFragment: "off", InBytes: 15360, OutBytes: 15360},
			[]string{"zapret2-v5", "set", "3", "7100", "6100", "32000", "2", "66000", "92", "8192", "off", "15360", "15360"}},
		{Zapret2Change{Action: "v5", Burst: 2, BurstWindow: 7100, Window: 6100, IdleResetMid: 0, BurstMid: 2, IdleReset: 30000, ShChop: 0, ShLimit: 8192, OtherFragment: "on", InBytes: 0, OutBytes: 0},
			[]string{"zapret2-v5", "set", "2", "7100", "6100", "0", "2", "30000", "0", "8192", "on", "0", "0"}},
		{Zapret2Change{Action: "v5", Burst: 0, BurstWindow: 7100, Window: 6100, IdleResetMid: 32000, BurstMid: 1, IdleReset: 66000, ShChop: 92, ShLimit: 8192}, nil},
		{Zapret2Change{Action: "v5", Burst: 2, BurstWindow: 7100, Window: 6100, IdleResetMid: 32000, BurstMid: 3, IdleReset: 66000, ShChop: 92, ShLimit: 8192}, nil},
		{Zapret2Change{Action: "v5", Burst: 3, BurstWindow: 7100, Window: 6100, IdleResetMid: 40000, BurstMid: 2, IdleReset: 30000, ShChop: 92, ShLimit: 8192}, nil},
		{Zapret2Change{Action: "v5", Burst: 3, BurstWindow: 7100, Window: 6100, IdleResetMid: 32000, BurstMid: 2, IdleReset: 66000, ShChop: 31, ShLimit: 8192}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 92, ReleaseAt: 8192, InBytes: 15360, OutBytes: 15360, TotalMin: 52224, TotalMax: 57344}, []string{"zapret2-v4", "set", "500", "512", "92", "8192", "15360", "15360", "52224", "57344"}},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 0, ReleaseAt: 8192, InBytes: 15360, OutBytes: 15360, TotalMin: 512, TotalMax: 2560}, []string{"zapret2-v4", "set", "500", "512", "0", "8192", "15360", "15360", "512", "2560"}},
		{Zapret2Change{Action: "v4", Win: 500, Len: 92, ReleaseAt: 8192}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 31, ReleaseAt: 8192}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 1461, ReleaseAt: 8192}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 92, ReleaseAt: 8192, InBytes: -1}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 92, ReleaseAt: 8192, InBytes: 1048577}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 92, ReleaseAt: 8192, TotalMin: 511, TotalMax: 3000}, nil},
		{Zapret2Change{Action: "v4", Win: 500, ACKWin: 512, Len: 92, ReleaseAt: 8192, TotalMin: 60000, TotalMax: 50000}, nil},
		{Zapret2Change{Action: "v3", Hold: 99, Total: 2560, Chop: 92}, nil},
		{Zapret2Change{Action: "v3", Hold: 4001, Total: 2560, Chop: 92}, nil},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 511, Chop: 92}, nil},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 200001, Chop: 92}, nil},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 55296, Chop: 31}, nil},
		{Zapret2Change{Action: "v3", Hold: 500, Total: 55296, Chop: 1461}, nil},
		{Zapret2Change{Action: "settings", Win: 256, Len: 256, ReleaseAt: 1400}, nil},
		{Zapret2Change{Action: "settings", Win: 768, Len: 256}, nil},
		{Zapret2Change{Action: "ios", IOS: "split", MSS: 63}, nil},
		{Zapret2Change{Action: "ios", IOS: "auto", MSS: 92}, nil},
		{Zapret2Change{Action: "add", Entry: "192.0.2.7/33"}, nil},
		{Zapret2Change{Action: "add", Entry: "2001:db8::/64"}, nil},
		{Zapret2Change{Action: "remove", Entry: "192.0.2.7 --help"}, nil},
	} {
		got, err := tt.change.args()
		if (tt.want == nil) != (err != nil) || !slices.Equal(got, tt.want) {
			t.Errorf("%+v: args = %v, error = %v, want %v", tt.change, got, err, tt.want)
		}
	}
}

func TestZapret2StatusOlderMTProxyL(t *testing.T) {
	for _, tt := range []struct {
		input string
		want  string
	}{
		{`{"applied":true,"service_active":true,"profile":"v2"}`, `{"applied":true,"service_active":true,"profile":"v2"}`},
		{`{"applied":true,"service_active":true,"profile":"v2","v2_ios":false}`, `{"applied":true,"service_active":true,"profile":"v2","v2_ios":false}`},
		{`{"applied":true,"service_active":true,"profile":"v3","v3_hold":"500","v3_total":"55296","v3_chop":"92"}`, `{"applied":true,"service_active":true,"profile":"v3","v3_hold":"500","v3_total":"55296","v3_chop":"92"}`},
	} {
		var status Zapret2Status
		if err := json.Unmarshal([]byte(tt.input), &status); err != nil {
			t.Fatal(err)
		}
		got, err := json.Marshal(status)
		if err != nil || string(got) != tt.want {
			t.Fatalf("status = %s, error = %v, want %s", got, err, tt.want)
		}
	}
}
