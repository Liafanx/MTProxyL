package mtproxylctl

import (
	"context"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
)

type Zapret2Change struct {
	ACKWin    int    `json:"ack_win"`
	InBytes   int    `json:"in_bytes"`
	OutBytes  int    `json:"out_bytes"`
	TotalMin  int    `json:"total_min"`
	TotalMax  int    `json:"total_max"`
	Action    string `json:"action"`
	Profile   string `json:"profile"`
	Win       int    `json:"win"`
	Len       int    `json:"len"`
	ReleaseAt int    `json:"release_at"`
	IOS       string `json:"ios"`
	MSS       int    `json:"mss"`
	Entry     string `json:"entry"`
	Hold      int    `json:"hold"`
	Total     int    `json:"total"`
	Chop      int    `json:"chop"`

	OtherFragment string `json:"other_fragment,omitempty"`

	Burst        int `json:"burst"`
	BurstWindow  int `json:"burst_window"`
	Window       int `json:"window"`
	IdleResetMid int `json:"idle_reset_mid"`
	BurstMid     int `json:"burst_mid"`
	IdleReset    int `json:"idle_reset"`
	ShChop       int `json:"sh_chop"`
	ShLimit      int `json:"sh_limit"`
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
		case "v4":
			return []string{"zapret2-v4", "on"}, nil
		case "v5":
			return []string{"zapret2-v5", "on"}, nil
		default:
			return nil, fmt.Errorf("Выберите профиль Zapret2 v1, v2, v3, v4 или v5")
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
		case "bypass", "exclude", "split", "normal":
		case "on":
			z.IOS = "split"
		case "off":
			z.IOS = "normal"
		default:
			return nil, fmt.Errorf("Выберите режим iOS: bypass, exclude, split или normal")
		}
		if z.MSS < 64 || z.MSS > 1460 {
			return nil, fmt.Errorf("Укажите MSS от 64 до 1460 байт")
		}
		return []string{"zapret2-ios", "set", z.IOS, strconv.Itoa(z.MSS)}, nil
	case "v3":
		if z.Hold < 100 || z.Hold > 4000 {
			return nil, fmt.Errorf("Укажите окно от 100 до 4000 байт")
		}
		if z.Total != 0 && (z.Total < 2600 || z.Total > 200000) {
			return nil, fmt.Errorf("Укажите объём потока 0 или от 2600 до 200000 байт")
		}
		if z.Chop != 0 && (z.Chop < 32 || z.Chop > 1460) {
			return nil, fmt.Errorf("Укажите фрагмент 0 или от 32 до 1460 байт")
		}
		args := []string{"zapret2-v3", "set", strconv.Itoa(z.Hold), strconv.Itoa(z.Total), strconv.Itoa(z.Chop)}
		switch z.OtherFragment {
		case "on", "off":
			args = append(args, z.OtherFragment)
		case "":
		default:
			return nil, fmt.Errorf("Фрагментация ответа для остальных устройств: on или off")
		}
		return args, nil
	case "v4":
		if z.Win < 2 || z.Win > 65535 || z.ACKWin < 1 || z.ACKWin > 65535 {
			return nil, fmt.Errorf("Укажите окно 2–65535 байт и ACK 1–65535 байт")
		}
		if z.Len != 0 && (z.Len < 32 || z.Len > 1460) {
			return nil, fmt.Errorf("Укажите фрагмент ответа 0 или от 32 до 1460 байт")
		}
		if z.ReleaseAt < 1 || z.ReleaseAt > 65535 || z.InBytes < 0 || z.InBytes > 1048576 || z.OutBytes < 0 || z.OutBytes > 1048576 {
			return nil, fmt.Errorf("Укажите предел 1–65535 и бюджеты 0–1048576 байт")
		}
		if z.TotalMin > z.TotalMax || !((z.TotalMin == 0 && z.TotalMax == 0) || (z.TotalMin >= 2600 && z.TotalMax <= 200000)) {
			return nil, fmt.Errorf("Объём v4: оба значения 0 или 2600–200000, минимум не больше максимума")
		}
		return []string{"zapret2-v4", "set", strconv.Itoa(z.Win), strconv.Itoa(z.ACKWin), strconv.Itoa(z.Len),
			strconv.Itoa(z.ReleaseAt), strconv.Itoa(z.InBytes), strconv.Itoa(z.OutBytes), strconv.Itoa(z.TotalMin), strconv.Itoa(z.TotalMax)}, nil
	case "v5":
		if z.Burst < 1 || z.Burst > 4 {
			return nil, fmt.Errorf("Укажите стартовый всплеск (burst) от 1 до 4 SYN")
		}
		if z.BurstWindow < 4000 || z.BurstWindow > 15000 || z.Window < 4000 || z.Window > 12000 {
			return nil, fmt.Errorf("Укажите паузу после burst 4000–15000 мс и интервал window 4000–12000 мс")
		}
		if z.IdleResetMid != 0 && (z.IdleResetMid < 15000 || z.IdleResetMid > 60000) {
			return nil, fmt.Errorf("Укажите промежуточный сброс 0 или от 15000 до 60000 мс")
		}
		if z.BurstMid < 1 || z.BurstMid > z.Burst {
			return nil, fmt.Errorf("Укажите burst_mid от 1 до burst (%d)", z.Burst)
		}
		if z.IdleReset < 20000 || z.IdleReset > 120000 || z.IdleReset < z.IdleResetMid {
			return nil, fmt.Errorf("Укажите полный сброс 20000–120000 мс (не меньше промежуточного)")
		}
		if z.ShChop != 0 && (z.ShChop < 32 || z.ShChop > 1460) {
			return nil, fmt.Errorf("Укажите фрагмент ServerHello 0 или от 32 до 1460 байт")
		}
		shLimit := z.ShLimit
		if shLimit == 0 {
			shLimit = 8192
		}
		if shLimit < 512 || shLimit > 65535 {
			return nil, fmt.Errorf("Укажите предел нарезки от 512 до 65535 байт")
		}
		other := z.OtherFragment
		if other == "" {
			other = "off"
		}
		if other != "on" && other != "off" {
			return nil, fmt.Errorf("Нарезка ServerHello для остальных устройств: on или off")
		}
		if z.InBytes < 0 || z.InBytes > 1048576 || z.OutBytes < 0 || z.OutBytes > 1048576 {
			return nil, fmt.Errorf("Укажите бюджеты очереди от 0 до 1048576 байт")
		}
		return []string{
			"zapret2-v5", "set",
			strconv.Itoa(z.Burst), strconv.Itoa(z.BurstWindow), strconv.Itoa(z.Window),
			strconv.Itoa(z.IdleResetMid), strconv.Itoa(z.BurstMid), strconv.Itoa(z.IdleReset),
			strconv.Itoa(z.ShChop), strconv.Itoa(shLimit), other,
			strconv.Itoa(z.InBytes), strconv.Itoa(z.OutBytes),
		}, nil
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
