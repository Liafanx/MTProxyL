-- Unit-тесты Lua-скрипта профиля Zapret2 v3.1 (paws + badsum + adaptive fallback + instance_cutoff).
local lua_path = arg[1]
assert(lua_path, "path to v3.1 lua script required")

VERDICT_PASS = 1
VERDICT_MODIFY = 2
VERDICT_DROP = 3
TH_FIN = 1
TH_SYN = 2
TH_RST = 4
TH_ACK = 16
TCP_KIND_TS = 8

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

function deepcopy(t)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deepcopy(v) end
	return r
end

function find_tcp_option(options, kind)
	for i, opt in ipairs(options or {}) do
		if opt.kind == kind then return i end
	end
	return nil
end

function DLOG() end
function ntop(ip) return tostring(ip) end

local fake_now = 1000.0
function clock_getfloattime() return fake_now end

local cutoffs = {}
function instance_cutoff(ctx, dir)
	cutoffs[#cutoffs + 1] = { dir = dir }
end

local sent_packets = {}
function rawsend_payload_segmented(desync, chunk, off)
	sent_packets[#sent_packets + 1] = {
		outgoing = desync.outgoing,
		flags = desync.dis.tcp.th_flags,
		seq = desync.dis.tcp.th_seq,
		ack = desync.dis.tcp.th_ack,
		ip_id = desync.dis.ip and desync.dis.ip.ip_id or nil,
		badsum = desync.arg and desync.arg.badsum or false,
		options = deepcopy(desync.dis.tcp.options),
		payload = chunk,
		len = #chunk,
		off = off or 0,
	}
	return true
end

-- Перехват логов fallback для проверки [fb] ON / RECOVERED / OFF.
local fb_logs = {}
local orig_stdout = io.stdout
io.stdout = {
	write = function(_, s) fb_logs[#fb_logs + 1] = s end,
	flush = function() end,
}

dofile(lua_path)

local function u32bin(v)
	v = v % 4294967296
	return string.char(
		math.floor(v / 16777216) % 256,
		math.floor(v / 65536) % 256,
		math.floor(v / 256) % 256,
		v % 256
	)
end

local function u32be(d, pos)
	return d:byte(pos) * 16777216 + d:byte(pos + 1) * 65536 + d:byte(pos + 2) * 256 + d:byte(pos + 3)
end

local TS_DATA = u32bin(500000) .. u32bin(100000)
local TS_OPTS = { { kind = 2 }, { kind = 4 }, { kind = 8, data = TS_DATA }, { kind = 1 }, { kind = 3 } }
local NOTS_OPTS = { { kind = 2 }, { kind = 1 }, { kind = 3 }, { kind = 1 }, { kind = 1 }, { kind = 4 } }
local IOS_OPTS = {
	{ kind = 2 }, { kind = 1 }, { kind = 3 },
	{ kind = 1 }, { kind = 1 }, { kind = 8, data = TS_DATA }, { kind = 4 },
}

local function base_arg(extra)
	local a = {
		mode = "ts", iosmode = "ts", nots = "badsum", fake = "ssh",
		hold = "500", shortch = "0", holdwin = "500", total = "2560", seg = "1280",
		tsback = "120000", seqoff = "1073741824", sh = "92", shlimit = "2048",
		ios = "all", other_fragment = "off", fb = "1",
		fb_fail = "3", fb_stall = "5000", fb_grace = "2000", fb_fwin = "120000",
		fb_ttl = "1800", fb_burst = "3", fb_bwin = "7100", fb_win = "6100",
		fb_mid = "32000", fb_bmid = "2", fb_reset = "66000",
	}
	for k, v in pairs(extra or {}) do a[k] = v end
	return a
end

local function make_pkt(opts)
	return {
		outgoing = opts.outgoing or false,
		arg = opts.arg or base_arg(),
		fwmark = 0x40000000,
		tcp_mss = 1400,
		track = { lua_state = opts.state or {} },
		dis = {
			ip = {
				ip_src = opts.src or "198.51.100.10",
				ip_dst = opts.dst or "203.0.113.1",
				ip_id = opts.ip_id or 1000,
			},
			tcp = {
				th_flags = opts.flags,
				th_win = opts.win or 64240,
				th_sport = opts.sport or 40000,
				th_dport = opts.dport or 443,
				th_seq = opts.seq or 1000,
				th_ack = opts.ack or 0,
				options = deepcopy(opts.tcp_opts or TS_OPTS),
			},
			payload = opts.payload or "",
		},
	}
end

local function make_ch(total_size)
	local body_len = total_size - 5
	return string.char(0x16, 0x03, 0x01, math.floor(body_len / 256), body_len % 256, 0x01)
		.. string.rep("C", body_len - 1)
end

local function has_log(pattern)
	for _, s in ipairs(fb_logs) do
		if s:find(pattern, 1, true) then return true end
	end
	return false
end

-- 1. TS-клиент (Android/Linux) с other_fragment=off (по умолчанию):
--    SYN+ACK win=500 -> CH режется (500, 17) -> ACK отправляет 2x1280 B SSH PAWS (TSval-120000, ip_id+32768) + хвост ->
--    SH не режется (VERDICT_PASS) и вызывается instance_cutoff(ctx, true); отдельно проверяем other_fragment=on -> 92+92+18.
sent_packets = {}
cutoffs = {}
local st1 = {}
assert(paws({}, make_pkt({ src = "198.51.100.11", flags = TH_SYN, seq = 1000, state = st1 })) == VERDICT_PASS)
local sa1 = make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 5000, ack = 1001, tcp_opts = TS_OPTS, state = st1 })
assert(paws({}, sa1) == VERDICT_MODIFY)
assert(sa1.dis.tcp.th_win == 500)
assert(paws({}, make_pkt({ flags = TH_ACK, seq = 1001, ack = 5001, payload = make_ch(517), state = st1 })) == VERDICT_DROP)
assert(#sent_packets == 1 and sent_packets[1].len == 500)
sent_packets = {}
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 5001, ack = 1501, ip_id = 1000, tcp_opts = TS_OPTS, state = st1 })) == VERDICT_PASS)
assert(#sent_packets == 3)
assert(sent_packets[1].len == 1280 and sent_packets[1].payload:sub(1, 7) == "SSH-2.0")
assert(sent_packets[2].len == 1280 and sent_packets[2].off == 1280)
assert(sent_packets[1].ip_id == (1000 + 32768) % 65536)
local ts_idx = find_tcp_option(sent_packets[1].options, TCP_KIND_TS)
assert(ts_idx and u32be(sent_packets[1].options[ts_idx].data, 1) == 500000 - 120000)
assert(sent_packets[3].len == 17 and sent_packets[3].outgoing == false)
sent_packets = {}
cutoffs = {}
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 5001, ack = 1518, payload = string.rep("S", 202), state = st1 })) == VERDICT_PASS)
assert(#sent_packets == 0)
assert(#cutoffs == 1 and cutoffs[1].dir == true)
-- TrueOK: ACK >= 100 байт реального ServerHello -> instance_cutoff(ctx, false).
cutoffs = {}
assert(paws({}, make_pkt({ flags = TH_ACK, seq = 1518, ack = 5203, state = st1 })) == VERDICT_PASS)
assert(st1.fb_entry and st1.fb_entry.ok == true)
assert(#cutoffs == 1 and cutoffs[1].dir == false)

-- Проверка other_fragment=on: ServerHello 202 B режется на 92+92+18.
sent_packets = {}
local st1_on = {}
local arg_on = base_arg({ other_fragment = "on" })
assert(paws({}, make_pkt({ src = "198.51.100.111", flags = TH_SYN, seq = 1000, state = st1_on, arg = arg_on })) == VERDICT_PASS)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 5000, ack = 1001, tcp_opts = TS_OPTS, state = st1_on, arg = arg_on })) == VERDICT_MODIFY)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 5001, ack = 1501, tcp_opts = TS_OPTS, state = st1_on, arg = arg_on })) == VERDICT_PASS)
sent_packets = {}
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 5001, ack = 1518, payload = string.rep("S", 202), state = st1_on, arg = arg_on })) == VERDICT_DROP)
assert(#sent_packets == 3 and sent_packets[1].len == 92 and sent_packets[2].len == 92 and sent_packets[3].len == 18)

-- 2. No-TS клиент (Windows): badsum (по умолчанию), badack (+66000) и datanoack (совместимость).
sent_packets = {}
local st_win = {}
assert(paws({}, make_pkt({ src = "198.51.100.12", flags = TH_SYN, seq = 2000, tcp_opts = NOTS_OPTS, state = st_win })) == VERDICT_PASS)
local sa_win = make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 7000, ack = 2001, tcp_opts = NOTS_OPTS, state = st_win })
assert(paws({}, sa_win) == VERDICT_MODIFY and sa_win.dis.tcp.th_win == 500)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 7001, ack = 2501, ip_id = 40000, tcp_opts = NOTS_OPTS, state = st_win })) == VERDICT_PASS)
assert(#sent_packets == 2)
assert(sent_packets[1].badsum == true and sent_packets[2].badsum == true)
assert(sent_packets[1].flags == TH_ACK and sent_packets[2].flags == TH_ACK)
assert(sent_packets[1].ip_id == (40000 + 32768) % 65536)
assert(sent_packets[1].len == 1280 and sent_packets[2].len == 1280)

-- nots=badack: ack = (orig_ack + 66000) % 2^32, badsum=false.
sent_packets = {}
local st_ba = {}
local arg_ba = base_arg({ nots = "badack" })
assert(paws({}, make_pkt({ src = "198.51.100.121", flags = TH_SYN, seq = 2000, tcp_opts = NOTS_OPTS, state = st_ba, arg = arg_ba })) == VERDICT_PASS)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 7000, ack = 2001, tcp_opts = NOTS_OPTS, state = st_ba, arg = arg_ba })) == VERDICT_MODIFY)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 7001, ack = 2501, tcp_opts = NOTS_OPTS, state = st_ba, arg = arg_ba })) == VERDICT_PASS)
assert(#sent_packets == 2)
assert(sent_packets[1].ack == (2501 + 66000) % 4294967296 and sent_packets[1].badsum == false)

-- nots=datanoack (обратная совместимость): flags == 0x08.
sent_packets = {}
local st_dna = {}
local arg_dna = base_arg({ nots = "datanoack" })
assert(paws({}, make_pkt({ src = "198.51.100.122", flags = TH_SYN, seq = 2000, tcp_opts = NOTS_OPTS, state = st_dna, arg = arg_dna })) == VERDICT_PASS)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 7000, ack = 2001, tcp_opts = NOTS_OPTS, state = st_dna, arg = arg_dna })) == VERDICT_MODIFY)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 7001, ack = 2501, tcp_opts = NOTS_OPTS, state = st_dna, arg = arg_dna })) == VERDICT_PASS)
assert(#sent_packets == 2 and sent_packets[1].flags == 0x08 and sent_packets[2].flags == 0x08)

-- 3. iOS в v3.1 (other_fragment=off, shlimit=2048): PAWS по TSval + точная нарезка SH до 2048 B + остаток одним куском + cutoff.
sent_packets = {}
cutoffs = {}
local st_ios = {}
assert(paws({}, make_pkt({ src = "198.51.100.13", flags = TH_SYN, win = 65535, seq = 3000, tcp_opts = IOS_OPTS, state = st_ios })) == VERDICT_PASS)
assert(st_ios.paws_ios == true)
local sa_ios = make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 9000, ack = 3001, tcp_opts = IOS_OPTS, state = st_ios })
assert(paws({}, sa_ios) == VERDICT_MODIFY and sa_ios.dis.tcp.th_win == 500)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 9001, ack = 3501, tcp_opts = IOS_OPTS, state = st_ios })) == VERDICT_PASS)
assert(#sent_packets == 2 and sent_packets[1].flags == TH_ACK)
sent_packets = {}
cutoffs = {}
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 9001, ack = 3600, payload = string.rep("S", 2500), state = st_ios })) == VERDICT_DROP)
-- 2048 / 92 = 22*92 + 24 = 23 куска, плюс 1 хвост 452 B = 24 пакета.
assert(#sent_packets == 24)
assert(sent_packets[23].len == 24 and sent_packets[23].off == 22 * 92)
assert(sent_packets[24].len == 452 and sent_packets[24].off == 2048)
assert(#cutoffs == 1 and cutoffs[1].dir == true)

-- 4. iOS в режиме bypass: без зажима окна, без PAWS, без нарезки, без fallback + instance_cutoff(ctx, nil).
sent_packets = {}
cutoffs = {}
local st_ios_bp = {}
local arg_bp = base_arg({ ios = "bypass" })
assert(paws({}, make_pkt({ src = "198.51.100.14", flags = TH_SYN, win = 65535, seq = 4000, tcp_opts = IOS_OPTS, state = st_ios_bp, arg = arg_bp })) == VERDICT_PASS)
assert(st_ios_bp.fb_entry == nil)
local sa_bp = make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 9500, ack = 4001, tcp_opts = IOS_OPTS, state = st_ios_bp, arg = arg_bp })
assert(paws({}, sa_bp) == VERDICT_PASS and sa_bp.dis.tcp.th_win == 64240)
assert(#sent_packets == 0)
assert(#cutoffs == 1 and cutoffs[1].dir == nil)

-- 5. shortch=517 пропускает PAWS для короткого CH=517B.
local st_sc = {}
local arg_sc = base_arg({ shortch = "517" })
assert(paws({}, make_pkt({ src = "198.51.100.15", flags = TH_SYN, seq = 100, state = st_sc, arg = arg_sc })) == VERDICT_PASS)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 200, ack = 101, tcp_opts = TS_OPTS, state = st_sc, arg = arg_sc })) == VERDICT_MODIFY)
assert(paws({}, make_pkt({ flags = TH_ACK, seq = 101, ack = 201, payload = make_ch(517), state = st_sc, arg = arg_sc })) == VERDICT_PASS)
assert(st_sc.paws_ready == true)

-- 6. Адаптивный fallback (fb=1): 3x paws_stall -> [fb] ON -> DROP -> PASS через 6.1с -> ретрансмит PASS -> RECOVERED -> mid/full reset -> OFF.
fb_logs = {}
local bad_ip = "198.51.100.20"
for i = 1, 3 do
	local st = {}
	assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 1000 * i, state = st })) == VERDICT_PASS)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 5000 * i, ack = 1000 * i + 1, tcp_opts = TS_OPTS, state = st })) == VERDICT_MODIFY)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 5000 * i + 1, ack = 1000 * i + 501, tcp_opts = TS_OPTS, state = st })) == VERDICT_PASS)
	-- Никакого TrueOK. Через 5.1с поток становится мёртвым paws_stall.
	fake_now = fake_now + 5.1
end
-- 4-й SYN оценивает 3-й мёртвый поток -> включает [fb] ON и сразу отбрасывает SYN!
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9001, state = {} })) == VERDICT_DROP)
assert(has_log("[fb] ON ip=" .. bad_ip .. " reason=paws_stall fails=3 ttl=1800s triggers=1"))
-- Через 3с всё ещё DROP.
fake_now = fake_now + 3.0
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9002, state = {} })) == VERDICT_DROP)
-- Через ещё 3.1с (итого 6.1с) -> PASS!
fake_now = fake_now + 3.1
local st_rec = {}
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9003, state = st_rec })) == VERDICT_PASS)
-- Повтор того же SYN в пределах 15с проходит без траты окна.
fake_now = fake_now + 1.0
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9003, state = st_rec })) == VERDICT_PASS)
-- Новый SYN до истечения 6.1с — DROP.
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9004, state = {} })) == VERDICT_DROP)
-- Пропущенный поток завершается TrueOK -> [fb] RECOVERED + instance_cutoff(ctx, false).
assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 8000, ack = 9004, tcp_opts = TS_OPTS, state = st_rec })) == VERDICT_MODIFY)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 8001, ack = 9504, tcp_opts = TS_OPTS, state = st_rec })) == VERDICT_PASS)
assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 8001, ack = 9600, payload = string.rep("S", 180), state = st_rec })) == VERDICT_PASS)
cutoffs = {}
assert(paws({}, make_pkt({ flags = TH_ACK, seq = 9600, ack = 8181, state = st_rec })) == VERDICT_PASS)
assert(has_log("[fb] RECOVERED ip=" .. bad_ip))
assert(#cutoffs == 1 and cutoffs[1].dir == false)
-- После паузы 32с восстанавливается bmid=2; 3-й SYN — DROP.
fake_now = fake_now + 33.0
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9101, state = {} })) == VERDICT_PASS)
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9102, state = {} })) == VERDICT_PASS)
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9103, state = {} })) == VERDICT_DROP)
-- После паузы 66с восстанавливается burst=3; 4-й SYN — DROP.
fake_now = fake_now + 66.0
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9201, state = {} })) == VERDICT_PASS)
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9202, state = {} })) == VERDICT_PASS)
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9203, state = {} })) == VERDICT_PASS)
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9204, state = {} })) == VERDICT_DROP)
-- Через fb_ttl=1800s -> [fb] OFF.
fake_now = fake_now + 1801.0
assert(paws({}, make_pkt({ src = bad_ip, flags = TH_SYN, seq = 9301, state = {} })) == VERDICT_PASS)
assert(has_log("[fb] OFF ip=" .. bad_ip))

-- 7. Защита от параллельной гонки: если после старта потока другой поток с того же IP получил TrueOK, первый не засчитывается как фейл.
fb_logs = {}
local race_ip = "198.51.100.21"
for i = 1, 4 do
	local st_slow, st_ok = {}, {}
	assert(paws({}, make_pkt({ src = race_ip, flags = TH_SYN, seq = 100 * i, state = st_slow })) == VERDICT_PASS)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 200 * i, ack = 100 * i + 1, tcp_opts = TS_OPTS, state = st_slow })) == VERDICT_MODIFY)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 200 * i + 1, ack = 100 * i + 501, tcp_opts = TS_OPTS, state = st_slow })) == VERDICT_PASS)
	fake_now = fake_now + 0.1
	assert(paws({}, make_pkt({ src = race_ip, flags = TH_SYN, seq = 300 * i, state = st_ok })) == VERDICT_PASS)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_SYN + TH_ACK, seq = 400 * i, ack = 300 * i + 1, tcp_opts = TS_OPTS, state = st_ok })) == VERDICT_MODIFY)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 400 * i + 1, ack = 300 * i + 501, tcp_opts = TS_OPTS, state = st_ok })) == VERDICT_PASS)
	assert(paws({}, make_pkt({ outgoing = true, flags = TH_ACK, seq = 400 * i + 1, ack = 300 * i + 600, payload = string.rep("S", 180), state = st_ok })) == VERDICT_PASS)
	assert(paws({}, make_pkt({ flags = TH_ACK, seq = 300 * i + 600, ack = 400 * i + 181, state = st_ok })) == VERDICT_PASS)
	fake_now = fake_now + 6.0
end
assert(not has_log("[fb] ON ip=" .. race_ip))

-- 8. Docker bridge=1 + fb=1: отброшенный SYN не занимает bridge_pending, ретрансмит после окна связывается с SYN+ACK.
local br_ip = "198.51.100.30"
local arg_br = base_arg({ bridge = "1" })
for i = 1, 3 do
	local st_in, st_out = {}, {}
	assert(paws({}, make_pkt({ src = br_ip, dst = "172.17.0.2", sport = 45000 + i, dport = 443, flags = TH_SYN, seq = 1000 + i, state = st_in, arg = arg_br })) == VERDICT_PASS)
	assert(paws({}, make_pkt({ outgoing = true, src = "203.0.113.1", dst = br_ip, sport = 443, dport = 45000 + i, flags = TH_SYN + TH_ACK, seq = 5000 + i, ack = 1000 + i + 1, tcp_opts = TS_OPTS, state = st_out, arg = arg_br })) == VERDICT_MODIFY)
	assert(paws({}, make_pkt({ outgoing = true, src = "203.0.113.1", dst = br_ip, sport = 443, dport = 45000 + i, flags = TH_ACK, seq = 5000 + i + 1, ack = 1000 + i + 501, tcp_opts = TS_OPTS, state = st_out, arg = arg_br })) == VERDICT_PASS)
	fake_now = fake_now + 5.1
end
-- Этот SYN отброшен лимитером и не должен оставить висящую запись в bridge_pending.
local drop_in = {}
assert(paws({}, make_pkt({ src = br_ip, dst = "172.17.0.2", sport = 46000, dport = 443, flags = TH_SYN, seq = 7777, state = drop_in, arg = arg_br })) == VERDICT_DROP)
assert(drop_in.bridge_flow == nil)
-- После окна 6.1с ретрансмит с тем же sport/seq проходит и связывается с исходящим SYN+ACK!
fake_now = fake_now + 6.2
local pass_in, pass_out = {}, {}
assert(paws({}, make_pkt({ src = br_ip, dst = "172.17.0.2", sport = 46000, dport = 443, flags = TH_SYN, seq = 7777, state = pass_in, arg = arg_br })) == VERDICT_PASS)
local sa_br = make_pkt({ outgoing = true, src = "203.0.113.1", dst = br_ip, sport = 443, dport = 46000, flags = TH_SYN + TH_ACK, seq = 8888, ack = 7778, tcp_opts = TS_OPTS, state = pass_out, arg = arg_br })
assert(paws({}, sa_br) == VERDICT_MODIFY and sa_br.dis.tcp.th_win == 500)
assert(pass_in.bridge_flow ~= nil and pass_in.bridge_flow == pass_out.bridge_flow)

io.stdout = orig_stdout
print("zapret2 v3.1 lua: ok")
