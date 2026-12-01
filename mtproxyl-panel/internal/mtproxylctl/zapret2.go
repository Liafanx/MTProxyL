package mtproxylctl

import (
	"context"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
)

type Zapret2Change struct {
	Action    string `json:"action"`
	Profile   string `json:"profile"`
	Win       int    `json:"win"`
	Len       int    `json:"len"`
	ReleaseAt int    `json:"release_at"`
	IOS       string `json:"ios"`
	MSS       int    `json:"mss"`
	Entry     string `json:"entry"`
	PaceRate  int    `json:"rate"`
	PaceBurst int    `json:"burst"`
}

func (z Zapret2Change) Validate() error {
	_, err := z.args()
	return err
}

func (z Zapret2Change) args() ([]string, error) {
	switch z.Action {
	case "profile":
		switch z.Profile {
		case "v1":
			return []string{"zapret2-v2", "off"}, nil
		case "v2":
			return []string{"zapret2-v2", "on"}, nil
		case "v3":
			return []string{"zapret2-v3", "on"}, nil
		default:
			return nil, fmt.Errorf("Выберите профиль Zapret2 v1, v2 или v3")
		}
	case "settings":
		if z.Len < 1 || z.Win <= z.Len || z.Win > 1400 {
			return nil, fmt.Errorf("Укажите окно до 1400 байт и длину от 1 байта, меньше окна")
		}
		if z.ReleaseAt < 1 || z.ReleaseAt > 65535 {
			return nil, fmt.Errorf("Укажите порог от 1 до 65535 байт")
		}
		return []string{"zapret2-v2", "set", strconv.Itoa(z.Win), strconv.Itoa(z.Len), strconv.Itoa(z.ReleaseAt)}, nil
	case "ios":
		switch z.IOS {
		case "exclude", "split", "normal":
		case "on":
			z.IOS = "split"
		case "off":
			z.IOS = "normal"
		default:
			return nil, fmt.Errorf("Выберите режим iOS: exclude, split или normal")
		}
		if z.MSS < 64 || z.MSS > 1460 {
			return nil, fmt.Errorf("Укажите MSS от 64 до 1460 байт")
		}
		return []string{"zapret2-ios", "set", z.IOS, strconv.Itoa(z.MSS)}, nil
	case "pace":
		if z.PaceRate < 1 || z.PaceRate > 14 {
			return nil, fmt.Errorf("Укажите темп от 1 до 14 рукопожатий на IP в минуту")
		}
		if z.PaceBurst < 1 || z.PaceBurst > 10 {
			return nil, fmt.Errorf("Укажите burst от 1 до 10")
		}
		return []string{"zapret2-v3", "set", strconv.Itoa(z.PaceRate), strconv.Itoa(z.PaceBurst)}, nil
	case "add", "remove":
		entry, err := normalizeZapret2Exclusion(z.Entry)
		if err != nil {
			return nil, err
		}
		return []string{"zapret2-exclude", z.Action, entry}, nil
	default:
		return nil, fmt.Errorf("Неизвестное действие Zapret2")
	}
}

func normalizeZapret2Exclusion(entry string) (string, error) {
	entry = strings.TrimSpace(entry)
	if addr, err := netip.ParseAddr(entry); err == nil && addr.Is4() {
		return addr.String(), nil
	}
	if prefix, err := netip.ParsePrefix(entry); err == nil && prefix.Addr().Is4() {
		if prefix.Bits() == 32 {
			return prefix.Addr().String(), nil
		}
		return prefix.Masked().String(), nil
	}
	return "", fmt.Errorf("Укажите IPv4-адрес или подсеть IPv4 в формате CIDR")
}

func (c *Client) Zapret2Exclusions(ctx context.Context) ([]string, error) {
	out, err := c.run(ctx, "nft", "zapret2-exclude", "list")
	if err != nil {
		return nil, err
	}
	entries := []string{}
	for _, line := range strings.Split(out, "\n") {
		if entry, err := normalizeZapret2Exclusion(line); err == nil {
			entries = append(entries, entry)
		}
	}
	return entries, nil
}

func (c *Client) ChangeZapret2(ctx context.Context, change Zapret2Change) (string, error) {
	args, err := change.args()
	if err != nil {
		return "", err
	}
	out, err := c.run(ctx, append([]string{"nft"}, args...)...)
	return stripANSI(out), err
}
