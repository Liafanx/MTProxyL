package mtproxylctl

import (
	"context"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
)

type Zapret2Change struct {
	Port      int    `json:"port"`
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

	Seg     int    `json:"seg"`
	Nots    string `json:"nots,omitempty"`
	Shortch int    `json:"shortch"`
	Fb      int    `json:"fb"`
	FbFail  int    `json:"fb_fail"`
	FbStall int    `json:"fb_stall"`
	FbGrace int    `json:"fb_grace"`
	FbFwin  int    `json:"fb_fwin"`
	FbTTL   int    `json:"fb_ttl"`
	FbBurst int    `json:"fb_burst"`
	FbBwin  int    `json:"fb_bwin"`
	FbWin   int    `json:"fb_win"`
	FbMid   int    `json:"fb_mid"`
	FbBmid  int    `json:"fb_bmid"`
	FbReset int    `json:"fb_reset"`
}

func (z Zapret2Change) Validate() error {
	_, err := z.args()
	return err
}

func (z Zapret2Change) args() ([]string, error) {
	switch z.Action {
	case "instance-add", "instance-start", "instance-stop", "instance-remove":
		if z.Port < 1 || z.Port > 65535 {
			return nil, fmt.Errorf("Укажите TCP-порт от 1 до 65535")
		}
		args := []string{"zapret2-instance", z.Action[len("instance-"):], strconv.Itoa(z.Port)}
		if z.Action == "instance-add" {
			switch z.Profile {
			case "v1", "v2", "v3", "v3.1", "v4", "v5", "v6":
				args = append(args, z.Profile)
			default:
				return nil, fmt.Errorf("Выберите профиль Zapret2")
			}
		}
		return args, nil
	case "profile":
		switch z.Profile {
		case "v1":
			return []string{"zapret2-v2", "off"}, nil
		case "v2":
			return []string{"zapret2-v2", "on"}, nil
		case "v3":
			return []string{"zapret2-v3", "on"}, nil
		case "v3.1":
			return []string{"zapret2-v3.1", "on"}, nil
		case "v4":
			return []string{"zapret2-v4", "on"}, nil
		case "v6":
			return []string{"zapret2-v6", "on"}, nil
		case "v5":
			return []string{"zapret2-v5", "on"}, nil
		default:
			return nil, fmt.Errorf("Выберите профиль Zapret2 v3.1, v6, v5, v4, v3, v2 или v1")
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
	case "v3.1":
		if z.Hold < 100 || z.Hold > 4000 {
			return nil, fmt.Errorf("Укажите окно SYN+ACK от 100 до 4000 байт")
		}
		if z.Total != 0 && (z.Total < 512 || z.Total > 200000) {
			return nil, fmt.Errorf("Укажите объём PAWS 0 или от 512 до 200000 байт")
		}
		if z.Seg < 512 || z.Seg > 1400 {
			return nil, fmt.Errorf("Укажите размер сегмента PAWS от 512 до 1400 байт")
		}
		if z.Chop != 0 && (z.Chop < 32 || z.Chop > 1460) {
			return nil, fmt.Errorf("Укажите фрагмент ответа 0 или от 32 до 1460 байт")
		}
		shLimit := z.ShLimit
		if shLimit == 0 {
			shLimit = 2048
		}
		if shLimit < 512 || shLimit > 65535 {
			return nil, fmt.Errorf("Укажите предел нарезки от 512 до 65535 байт")
		}
		other := z.OtherFragment
		if other == "" {
			other = "off"
		}
		if other != "on" && other != "off" {
			return nil, fmt.Errorf("Нарезка ответа для остальных устройств: on или off")
		}
		nots := z.Nots
		if nots == "" {
			nots = "badsum"
		}
		switch nots {
		case "badsum", "badack", "badseq", "datanoack", "chop":
		default:
			return nil, fmt.Errorf("Метод без TCP Timestamps: badsum, badack, badseq, datanoack или chop")
		}
		if z.Shortch != 0 && (z.Shortch < 100 || z.Shortch > 1000) {
			return nil, fmt.Errorf("Укажите порог короткого CH 0 или от 100 до 1000 байт")
		}
		if z.InBytes < 0 || z.InBytes > 1048576 || z.OutBytes < 0 || z.OutBytes > 1048576 {
			return nil, fmt.Errorf("Укажите бюджеты очереди от 0 до 1048576 байт")
		}
		if z.Fb != 0 && z.Fb != 1 {
			return nil, fmt.Errorf("Fallback-лимитер (fb): 0 или 1")
		}
		if z.FbFail < 1 || z.FbFail > 20 {
			return nil, fmt.Errorf("Укажите порог сбоев (fb_fail) от 1 до 20")
		}
		if z.FbStall < 1000 || z.FbStall > 60000 {
			return nil, fmt.Errorf("Укажите таймаут зависания (fb_stall) 1000–60000 мс")
		}
		if z.FbGrace < 500 || z.FbGrace > 30000 {
			return nil, fmt.Errorf("Укажите выдержку FIN/RST (fb_grace) 500–30000 мс")
		}
		if z.FbFwin < 10000 || z.FbFwin > 600000 {
			return nil, fmt.Errorf("Укажите окно связности (fb_fwin) 10000–600000 мс")
		}
		if z.FbTTL < 60 || z.FbTTL > 86400 {
			return nil, fmt.Errorf("Укажите длительность fallback (fb_ttl) 60–86400 с")
		}
		if z.FbBurst < 1 || z.FbBurst > 4 {
			return nil, fmt.Errorf("Укажите стартовый burst (fb_burst) от 1 до 4 SYN")
		}
		if z.FbBwin < 4000 || z.FbBwin > 15000 || z.FbWin < 4000 || z.FbWin > 12000 {
			return nil, fmt.Errorf("Укажите паузу после burst 4000–15000 мс и интервал 4000–12000 мс")
		}
		if z.FbMid != 0 && (z.FbMid < 15000 || z.FbMid > 60000) {
			return nil, fmt.Errorf("Укажите промежуточный сброс (fb_mid) 0 или 15000–60000 мс")
		}
		if z.FbBmid < 1 || z.FbBmid > z.FbBurst {
			return nil, fmt.Errorf("Укажите всплеск после mid (fb_bmid) от 1 до %d", z.FbBurst)
		}
		if z.FbReset < 20000 || z.FbReset > 120000 || z.FbReset < z.FbMid {
			return nil, fmt.Errorf("Укажите полный сброс (fb_reset) 20000–120000 мс (не меньше fb_mid)")
		}
		return []string{
			"zapret2-v3.1", "set",
			strconv.Itoa(z.Hold), strconv.Itoa(z.Total), strconv.Itoa(z.Seg),
			strconv.Itoa(z.Chop), strconv.Itoa(shLimit), other, nots, strconv.Itoa(z.Shortch),
			strconv.Itoa(z.InBytes), strconv.Itoa(z.OutBytes),
			strconv.Itoa(z.Fb), strconv.Itoa(z.FbFail), strconv.Itoa(z.FbStall),
			strconv.Itoa(z.FbGrace), strconv.Itoa(z.FbFwin), strconv.Itoa(z.FbTTL),
			strconv.Itoa(z.FbBurst), strconv.Itoa(z.FbBwin), strconv.Itoa(z.FbWin),
			strconv.Itoa(z.FbMid), strconv.Itoa(z.FbBmid), strconv.Itoa(z.FbReset),
		}, nil
	case "v3":
		if z.Hold < 100 || z.Hold > 4000 {
			return nil, fmt.Errorf("Укажите окно от 100 до 4000 байт")
		}
		if z.Total != 0 && (z.Total < 512 || z.Total > 200000) {
			return nil, fmt.Errorf("Укажите объём потока 0 или от 512 до 200000 байт")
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
		if z.TotalMin > z.TotalMax || !((z.TotalMin == 0 && z.TotalMax == 0) || (z.TotalMin >= 512 && z.TotalMax <= 200000)) {
			return nil, fmt.Errorf("Объём v4: оба значения 0 или 512–200000, минимум не больше максимума")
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
