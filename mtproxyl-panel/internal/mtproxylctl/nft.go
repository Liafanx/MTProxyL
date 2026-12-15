package mtproxylctl

import (
	"context"
	"encoding/json"
	"fmt"
	"regexp"
	"strings"
)

// NftParam is one entry of MTProxyL's settable-parameter catalog.
type NftParam struct {
	Key         string `json:"key"`
	Validator   string `json:"validator"`
	Description string `json:"description"`
	Value       string `json:"value"`
}

// NftStatus is the output of `mtproxyl nft status --json`.
type NftStatus struct {
	Nft struct {
		Enabled       bool   `json:"enabled"`
		Mode          string `json:"mode"`
		ServiceActive bool   `json:"service_active"`
		Port          int    `json:"port,omitempty"`
		RulesActive   bool   `json:"rules_active,omitempty"`
	} `json:"nft"`
	IosFixV1 struct {
		Enabled bool `json:"enabled"`
	} `json:"ios_fix_v1"`
	IosFixV2 struct {
		Enabled bool `json:"enabled"`
	} `json:"ios_fix_v2"`
	Zapret2 Zapret2Status `json:"zapret2"`
	MekoOpt struct {
		Applied bool `json:"applied"`
	} `json:"meko_opt"`
	// ServerIPs — выбранные публичные адреса и охват правил; nil у MTProxyL
	// до 1.7.8.
	ServerIPs *NftServerIPs `json:"server_ips,omitempty"`
	Params    []NftParam    `json:"params"`
}

type Zapret2Instance struct {
	Port          int    `json:"port"`
	Profile       string `json:"profile"`
	ServiceActive bool   `json:"service_active"`
}

type Zapret2Status struct {
	Port       int                `json:"port,omitempty"`
	Instances  *[]Zapret2Instance `json:"instances,omitempty"`
	V4Win      string             `json:"v4_win,omitempty"`
	V4ACKWin   string             `json:"v4_ack_win,omitempty"`
	V4Split    string             `json:"v4_split,omitempty"`
	V4Release  string             `json:"v4_release,omitempty"`
	V4InBytes  string             `json:"v4_in_bytes,omitempty"`
	V4OutBytes string             `json:"v4_out_bytes,omitempty"`
	V4TotalMin string             `json:"v4_total_min,omitempty"`
	V4TotalMax string             `json:"v4_total_max,omitempty"`

	V6Supported     bool   `json:"v6_supported,omitempty"`
	V5Burst         string `json:"v5_burst,omitempty"`
	V5BurstWindow   string `json:"v5_burst_window,omitempty"`
	V5Window        string `json:"v5_window,omitempty"`
	V5IdleResetMid  string `json:"v5_idle_reset_mid,omitempty"`
	V5BurstMid      string `json:"v5_burst_mid,omitempty"`
	V5IdleReset     string `json:"v5_idle_reset,omitempty"`
	V5ShChop        string `json:"v5_sh_chop,omitempty"`
	V5ShLimit       string `json:"v5_sh_limit,omitempty"`
	V5OtherFragment string `json:"v5_other_fragment,omitempty"`
	V5InBytes       string `json:"v5_in_bytes,omitempty"`
	V5OutBytes      string `json:"v5_out_bytes,omitempty"`

	Applied       bool   `json:"applied"`
	ServiceActive bool   `json:"service_active"`
	Profile       string `json:"profile,omitempty"`
	V2Win         string `json:"v2_win,omitempty"`
	V2Len         string `json:"v2_len,omitempty"`
	V2Release     string `json:"v2_release_at,omitempty"`
	IOS           string `json:"ios,omitempty"`
	IOSMSS        string `json:"ios_mss,omitempty"`
	V2IOS         *bool  `json:"v2_ios,omitempty"` // V2IOS и V2IOSMSS — прежние имена, нужны для скриптов до 1.8.9
	V2IOSMSS      string `json:"v2_ios_mss,omitempty"`
	V3Hold        string `json:"v3_hold,omitempty"`
	V3Total       string `json:"v3_total,omitempty"`
	V3Chop        string `json:"v3_chop,omitempty"`

	V31Hold          string `json:"v31_hold,omitempty"`
	V31Total         string `json:"v31_total,omitempty"`
	V31Seg           string `json:"v31_seg,omitempty"`
	V31Chop          string `json:"v31_chop,omitempty"`
	V31ShLimit       string `json:"v31_sh_limit,omitempty"`
	V31OtherFragment string `json:"v31_other_fragment,omitempty"`
	V31Nots          string `json:"v31_nots,omitempty"`
	V31Shortch       string `json:"v31_shortch,omitempty"`
	V31InBytes       string `json:"v31_in_bytes,omitempty"`
	V31OutBytes      string `json:"v31_out_bytes,omitempty"`
	V31Fb            string `json:"v31_fb,omitempty"`
	V31FbFail        string `json:"v31_fb_fail,omitempty"`
	V31FbStall       string `json:"v31_fb_stall,omitempty"`
	V31FbGrace       string `json:"v31_fb_grace,omitempty"`
	V31FbFwin        string `json:"v31_fb_fwin,omitempty"`
	V31FbTTL         string `json:"v31_fb_ttl,omitempty"`
	V31FbBurst       string `json:"v31_fb_burst,omitempty"`
	V31FbBwin        string `json:"v31_fb_bwin,omitempty"`
	V31FbWin         string `json:"v31_fb_win,omitempty"`
	V31FbMid         string `json:"v31_fb_mid,omitempty"`
	V31FbBmid        string `json:"v31_fb_bmid,omitempty"`
	V31FbReset       string `json:"v31_fb_reset,omitempty"`

	IOSBypassSupported bool   `json:"ios_bypass_supported,omitempty"`
	V3OtherFragment    string `json:"v3_other_fragment,omitempty"`
}

// NftServerIPs mirrors `mtproxyl ips --json`.
type NftServerIPs struct {
	ServerIPs  string   `json:"server_ips"`
	Selected   []string `json:"selected"`
	Detected   []string `json:"detected"`
	ListenPort int      `json:"listen_port"`
	Nft        string   `json:"nft"`
	Zapret2    string   `json:"zapret2"`
	LinksHost  string   `json:"links_host"`
}

// nftParamKeyRe bounds what may be passed as a parameter name: the key becomes
// an argument to a sudo-invoked command, so it is matched against a shape
// rather than escaped. MTProxyL validates it too; this is the near-side guard.
var nftParamKeyRe = regexp.MustCompile(`^[A-Z][A-Z0-9_]{1,63}$`)

// nftParamValueRe rejects anything that is not a plain scalar. Real values are
// rates ("15/second"), durations ("60s"), integers, booleans, enum words,
// hex marks ("0x40"), port lists ("443,9000-9100") and interface lists
// ("awg* wg* tun*"). The value travels as one argv element, never as a shell
// string, so a space inside it is not a separator; MTProxyL stores it single
// quoted, and a quote is not in the allowed set.
var nftParamValueRe = regexp.MustCompile(`^[A-Za-z0-9_,:/.* -]*$`)

// ValidateNftParam checks a key/value pair before it reaches the CLI.
func ValidateNftParam(key, value string) error {
	if !nftParamKeyRe.MatchString(key) {
		return fmt.Errorf("invalid parameter name %q", key)
	}
	if len(value) > 256 {
		return fmt.Errorf("value too long")
	}
	if !nftParamValueRe.MatchString(value) {
		return fmt.Errorf("value contains unsupported characters")
	}
	// A leading dash would be parsed as an option by the command, not as a
	// value. Dashes are legitimate inside values ("icmp-host-unreachable",
	// "9000-9100"), so only the first character is restricted.
	if strings.HasPrefix(value, "-") {
		return fmt.Errorf("value must not start with a dash")
	}
	return nil
}

// NftStatus reports the limiter, iOS fixes, Zapret2 state and current parameters.
func (c *Client) NftStatus(ctx context.Context) (*NftStatus, error) {
	out, err := c.run(ctx, "nft", "status", "--json")
	if err != nil {
		return nil, err
	}
	var st NftStatus
	if err := json.Unmarshal([]byte(firstJSONLine(out)), &st); err != nil {
		return nil, fmt.Errorf("parse nft status: %w", err)
	}
	if st.Params == nil {
		st.Params = []NftParam{}
	}
	return &st, nil
}

// SetNftParam changes a stored parameter. Kernel rules are not reapplied —
// MTProxyL keeps those steps separate, and so does the UI.
func (c *Client) SetNftParam(ctx context.Context, key, value string) (string, error) {
	if err := ValidateNftParam(key, value); err != nil {
		return "", err
	}
	out, err := c.run(ctx, "nft", "set", key, value)
	return stripANSI(out), err
}

// NftAction is a limiter/fix command that takes no arguments.
type NftAction string

const (
	NftApply        NftAction = "apply"
	NftRemove       NftAction = "remove"
	NftService      NftAction = "service"
	NftSmart        NftAction = "smart"
	NftSmartDec2026 NftAction = "smart-dec2026"
	NftIos1On       NftAction = "ios1"
	NftIos1Off      NftAction = "ios1-off"
	NftIos2On       NftAction = "ios2"
	NftIos2Off      NftAction = "ios2-off"
	Zapret2Install  NftAction = "zapret2"
	Zapret2Start    NftAction = "zapret2-start"
	Zapret2Stop     NftAction = "zapret2-stop"
	Zapret2Remove   NftAction = "zapret2-rm"
	Zapret2Wscale   NftAction = "zapret2-wscale"
	NftDropCounters NftAction = "drop"
)

// nftActions is the allowlist of subcommands the panel may invoke. A map keeps
// an arbitrary string from ever reaching the CLI.
var nftActions = map[NftAction]bool{
	NftApply: true, NftRemove: true, NftService: true, NftSmart: true, NftSmartDec2026: true,
	NftIos1On: true, NftIos1Off: true, NftIos2On: true, NftIos2Off: true,
	Zapret2Install: true, Zapret2Start: true, Zapret2Stop: true,
	Zapret2Remove: true, Zapret2Wscale: true, NftDropCounters: true,
}

// ValidNftAction reports whether a is a recognised action.
func ValidNftAction(a NftAction) bool { return nftActions[a] }

// RunNftAction executes one of the allowlisted limiter/fix commands. Several
// are wizards that, under assume-yes, run with the values SetNftParam wrote —
// hence the «set parameters, then apply» flow.
func (c *Client) RunNftAction(ctx context.Context, a NftAction) (string, error) {
	if !ValidNftAction(a) {
		return "", fmt.Errorf("unknown nft action %q", a)
	}
	out, err := c.run(ctx, "nft", string(a))
	return stripANSI(out), err
}

// NftPreset switches the limiter preset (classic, smart or smart_dec2026).
func (c *Client) NftPreset(ctx context.Context, preset string) (string, error) {
	if preset != "classic" && preset != "smart" && preset != "smart_dec2026" {
		return "", fmt.Errorf("unknown preset %q", preset)
	}
	out, err := c.run(ctx, "nft", "preset", preset)
	return stripANSI(out), err
}
