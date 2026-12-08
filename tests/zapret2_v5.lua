-- Unit-тесты Lua-скрипта профиля Zapret2 v5 (syn_limit).
local lua_path = arg[1]
assert(lua_path, "path to v5 lua script required")

VERDICT_PASS = 1
VERDICT_MODIFY = 2
VERDICT_DROP = 3
TH_FIN = 1
TH_SYN = 2
TH_RST = 4
TH_ACK = 16
b_debug = false

function bitand(a, b)
	local res, bit = 0, 1
	while a > 0 and b > 0 do
		if (a % 2 == 1) and (b % 2 == 1) then res = res + bit end
		a = math.floor(a / 2)
		b = math.floor(b / 2)
		bit = bit * 2
	end
	return res
end

function DLOG() end
function ntop(ip) return tostring(ip) end

local fake_now = 1000.0
function clock_getfloattime() return fake_now end

local sent_segments = {}
local cutoff_calls = 0

function rawsend_payload_segmented(_, chunk, off)
	sent_segments[#sent_segments + 1] = { len = #chunk, off = off or 0 }
	return true
end

function instance_cutoff()
	cutoff_calls = cutoff_calls + 1
end

dofile(lua_path)

local IOS_OPTS = {
	{ kind = 2 }, { kind = 1 }, { kind = 3 },
	{ kind = 1 }, { kind = 1 }, { kind = 8 }, { kind = 4 },
}
local ANDROID_OPTS = {
	{ kind = 2 }, { kind = 4 }, { kind = 8 }, { kind = 1 }, { kind = 3 },
}

local function make_desync(opts)
	return {
		outgoing = opts.outgoing or false,
		arg = opts.arg or {
			burst = "3", burst_window = "7100", window = "6100",
			idle_reset_mid = "32000", burst_mid = "2", idle_reset = "66000",
			sh_chop = "92", sh_limit = "8192", ios = "split", other_fragment = "off",
		},
		track = { lua_state = opts.state or {} },
		dis = {
			ip = { ip_src = opts.src or "198.51.100.10", ip_dst = opts.dst or "203.0.113.1" },
			tcp = {
				th_flags = opts.flags,
				th_win = opts.win or 64240,
				th_sport = opts.sport or 40000,
				th_dport = opts.dport or 443,
				th_seq = opts.seq or 1000,
				th_ack = opts.ack or 0,
				options = opts.tcp_opts or ANDROID_OPTS,
			},
			payload = opts.payload or "",
		},
	}
end

local function make_client_hello(total_size)
	local body_len = total_size - 5
	local hi = math.floor(body_len / 256)
	local lo = body_len % 256
	return string.char(22, 3, 1, hi, lo, 1) .. string.rep("A", body_len - 1)
end

-- 1. Non-iOS: burst=3 -> 4-й DROP на +5000ms -> PASS на +7100ms -> DROP на +5000ms -> PASS на +6100ms.
local ip1 = "198.51.100.11"
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 100 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 200 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 300 })) == VERDICT_PASS)
fake_now = fake_now + 5.0
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 400 })) == VERDICT_DROP)
fake_now = fake_now + 2.1 -- итого +7.1s от 3-го SYN
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 400 })) == VERDICT_PASS)
fake_now = fake_now + 5.0
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 500 })) == VERDICT_DROP)
fake_now = fake_now + 1.1 -- итого +6.1s
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 500 })) == VERDICT_PASS)

-- 2. Ступенчатый сброс: +32s -> burst_mid=2, 3-й DROP; +66s -> burst=3, 4-й DROP.
fake_now = fake_now + 32.0
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 600 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 601 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 602 })) == VERDICT_DROP)
-- После burst_mid=2 (меньше burst=3) пауза равна обычному window=6.1s, а не burst_window=7.1s.
fake_now = fake_now + 6.1
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 602 })) == VERDICT_PASS)

fake_now = fake_now + 66.0
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 700 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 701 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 702 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip1, flags = TH_SYN, seq = 703 })) == VERDICT_DROP)

-- 3. Дедупликация ретрансмита уже пропущенного SYN в пределах 15с.
local ip2 = "198.51.100.12"
local st_dedup = {}
assert(syn_limit({}, make_desync({ src = ip2, flags = TH_SYN, seq = 9001, state = st_dedup })) == VERDICT_PASS)
fake_now = fake_now + 1.0
assert(syn_limit({}, make_desync({ src = ip2, flags = TH_SYN, seq = 9001, state = st_dedup })) == VERDICT_PASS)
-- Оставшиеся 2 из burst=3 всё ещё доступны.
assert(syn_limit({}, make_desync({ src = ip2, flags = TH_SYN, seq = 9002 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip2, flags = TH_SYN, seq = 9003 })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip2, flags = TH_SYN, seq = 9004 })) == VERDICT_DROP)

-- 4. iOS в режиме split (по умолчанию): 10 SYN подряд PASS, ServerHello 202B -> 92+92+18 и VERDICT_DROP.
local ip_ios = "198.51.100.20"
for i = 1, 10 do
	assert(syn_limit({}, make_desync({
		src = ip_ios, flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 1000 + i,
	})) == VERDICT_PASS)
end
local ios_st = {}
sent_segments = {}
assert(syn_limit({}, make_desync({
	src = ip_ios, flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 5000, state = ios_st,
})) == VERDICT_PASS)
assert(syn_limit({}, make_desync({
	outgoing = true, flags = TH_SYN + TH_ACK, seq = 8000, ack = 5001, state = ios_st,
})) == VERDICT_PASS)
assert(syn_limit({}, make_desync({
	flags = TH_ACK, seq = 5001, payload = make_client_hello(517), state = ios_st,
})) == VERDICT_PASS)
assert(syn_limit({}, make_desync({
	outgoing = true, flags = TH_ACK, seq = 8001, payload = string.rep("S", 202), state = ios_st,
})) == VERDICT_DROP)
assert(#sent_segments == 3 and sent_segments[1].len == 92 and sent_segments[2].len == 92 and sent_segments[3].len == 18)

-- 5. Non-iOS при other_fragment=off (по умолчанию): ServerHello НЕ режется, сразу cutoff.
local other_off_st = {}
sent_segments = {}
cutoff_calls = 0
assert(syn_limit({}, make_desync({ src = "198.51.100.30", flags = TH_SYN, seq = 1000, state = other_off_st })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 2000, ack = 1001, state = other_off_st })) == VERDICT_PASS)
assert(cutoff_calls >= 1 and #sent_segments == 0)

-- 6. Non-iOS при other_fragment=on: ServerHello режется 92+92+18.
local arg_all = {
	burst = "3", burst_window = "7100", window = "6100",
	idle_reset_mid = "32000", burst_mid = "2", idle_reset = "66000",
	sh_chop = "92", sh_limit = "8192", ios = "split", other_fragment = "on",
}
local other_on_st = {}
sent_segments = {}
assert(syn_limit({}, make_desync({ src = "198.51.100.31", flags = TH_SYN, seq = 3000, state = other_on_st, arg = arg_all })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 4000, ack = 3001, state = other_on_st, arg = arg_all })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ flags = TH_ACK, seq = 3001, payload = make_client_hello(517), state = other_on_st, arg = arg_all })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ outgoing = true, flags = TH_ACK, seq = 4001, payload = string.rep("S", 202), state = other_on_st, arg = arg_all })) == VERDICT_DROP)
assert(#sent_segments == 3 and sent_segments[1].len == 92 and sent_segments[2].len == 92 and sent_segments[3].len == 18)

-- 7. iOS в режиме bypass: мимо лимитера и без нарезки.
local arg_bypass = {
	burst = "1", burst_window = "7100", window = "6100",
	idle_reset_mid = "32000", burst_mid = "1", idle_reset = "66000",
	sh_chop = "92", sh_limit = "8192", ios = "bypass", other_fragment = "on",
}
local bypass_st = {}
sent_segments = {}
for i = 1, 5 do
	assert(syn_limit({}, make_desync({
		src = "198.51.100.40", flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 100 + i, state = bypass_st, arg = arg_bypass,
	})) == VERDICT_PASS)
end
assert(syn_limit({}, make_desync({
	outgoing = true, flags = TH_ACK, seq = 2001, payload = string.rep("S", 202), state = bypass_st, arg = arg_bypass,
})) == VERDICT_PASS)
assert(#sent_segments == 0)

-- 8. iOS в режиме normal: попадает под общий SYN-лимитер.
local arg_norm = {
	burst = "2", burst_window = "7100", window = "6100",
	idle_reset_mid = "32000", burst_mid = "1", idle_reset = "66000",
	sh_chop = "92", sh_limit = "8192", ios = "normal", other_fragment = "off",
}
local ip_ios_norm = "198.51.100.41"
assert(syn_limit({}, make_desync({ src = ip_ios_norm, flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 1, arg = arg_norm })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip_ios_norm, flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 2, arg = arg_norm })) == VERDICT_PASS)
assert(syn_limit({}, make_desync({ src = ip_ios_norm, flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 3, arg = arg_norm })) == VERDICT_DROP)

-- 9. Docker bridge=1: связывание SYN (до DNAT) и SYN+ACK (после SNAT) сохраняет chop для iOS.
local arg_bridge = {
	burst = "3", burst_window = "7100", window = "6100",
	idle_reset_mid = "32000", burst_mid = "2", idle_reset = "66000",
	sh_chop = "92", sh_limit = "8192", ios = "split", other_fragment = "off", bridge = "1",
}
local in_track_st, out_track_st = {}, {}
sent_segments = {}
assert(syn_limit({}, make_desync({
	src = "198.51.100.50", dst = "172.17.0.2", sport = 55555, dport = 443,
	flags = TH_SYN, win = 65535, tcp_opts = IOS_OPTS, seq = 7000, state = in_track_st, arg = arg_bridge,
})) == VERDICT_PASS)
assert(syn_limit({}, make_desync({
	outgoing = true, src = "203.0.113.1", dst = "198.51.100.50", sport = 443, dport = 55555,
	flags = TH_SYN + TH_ACK, seq = 9000, ack = 7001, state = out_track_st, arg = arg_bridge,
})) == VERDICT_PASS)
assert(syn_limit({}, make_desync({
	src = "198.51.100.50", dst = "172.17.0.2", sport = 55555, dport = 443,
	flags = TH_ACK, seq = 7001, payload = make_client_hello(517), state = in_track_st, arg = arg_bridge,
})) == VERDICT_PASS)
assert(syn_limit({}, make_desync({
	outgoing = true, src = "203.0.113.1", dst = "198.51.100.50", sport = 443, dport = 55555,
	flags = TH_ACK, seq = 9001, payload = string.rep("S", 202), state = out_track_st, arg = arg_bridge,
})) == VERDICT_DROP)
assert(#sent_segments == 3 and sent_segments[1].len == 92 and sent_segments[2].len == 92 and sent_segments[3].len == 18)

print("zapret2 v5 lua: ok")
