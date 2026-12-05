-- Проверки границ TCP, повторов и направлений v4 без отправки пакетов.
TH_FIN, TH_SYN, TH_RST, TH_ACK = 1, 2, 4, 16
VERDICT_PASS, VERDICT_MODIFY, VERDICT_DROP = 0, 1, 2
function bitand(a, b)
    local value, bit = 0, 1
    while b > 0 do
        if a % 2 == 1 and b % 2 == 1 then value = value + bit end
        a, b, bit = math.floor(a / 2), math.floor(b / 2), bit * 2
    end
    return value
end
function deepcopy(v)
    if type(v) ~= "table" then return v end
    local copy = {}
    for k, item in pairs(v) do copy[k] = deepcopy(item) end
    return copy
end
local sent, cut, fail = {}, {}, false
function instance_cutoff(_, direction) cut[#cut + 1] = direction == nil and "both" or tostring(direction) end
function rawsend_payload_segmented(d, payload, offset)
    sent[#sent + 1] = {dis = deepcopy(d.dis), payload = payload, offset = offset or 0,
        badsum = d.arg.badsum, ifout = d.ifout, outgoing = d.outgoing}
    return not fail
end
local function number(v)
    v = v % 4294967296
    return string.char(math.floor(v / 16777216) % 256, math.floor(v / 65536) % 256,
        math.floor(v / 256) % 256, v % 256)
end
local function ts(a, b) return {kind = 8, data = number(a) .. number(b)} end
local function options(shift, ios, timestamps)
    if ios then return {{kind = 2}, {kind = 1}, {kind = 3, data = string.char(shift)},
        {kind = 1}, {kind = 1}, ts(100, 200), {kind = 4}} end
    local list = {{kind = 2}, {kind = 3, data = string.char(shift)}}
    if timestamps then list[#list + 1] = ts(100, 200) end
    return list
end
local root = assert(arg[1])
local function connection(mode, server_shift, ios, timestamps, bridge, cisn)
    dofile(root .. "/" .. mode .. ".lua")
    local handler = lets_resend
    local incoming, outgoing = {lua_state = {}}, {lua_state = {}}
    if not bridge then outgoing = incoming end
    cisn = cisn or 99
    local function send(out, flags, payload, ack, seq)
        local dis = {ip = {ip_src = out and "192.0.2.1" or "198.51.100.1",
            ip_dst = out and "198.51.100.1" or (bridge and "203.0.113.1" or "192.0.2.1")},
            tcp = {th_sport = out and 443 or 50000, th_dport = out and 50000 or 443,
                th_flags = flags, th_win = ios and not out and 65535 or 64000,
                th_seq = seq or (out and 1000 or cisn), th_ack = ack or (out and (cisn + 1) % 4294967296 or 1001),
                options = options(out and server_shift or 5, ios and not out, timestamps)}, payload = payload or ""}
        if out and timestamps then dis.tcp.options = {{kind = 3, data = string.char(server_shift)}, ts(200, 100)} end
        local d = {dis = dis, track = out and outgoing or incoming, outgoing = out, arg = bridge and {bridge = "1"} or {},
            fwmark = 0, ifout = out and "wan" or "lan", tcp_mss = 1460}
        local verdict = handler({}, d)
        return verdict, dis, d
    end
    sent, cut, fail = {}, {}, false
    assert(send(false, TH_SYN) == VERDICT_PASS)
    local verdict, dis = send(true, TH_SYN + TH_ACK)
    return send, incoming.lua_state.v4_flow or incoming.lua_state, verdict, dis
end

-- non-iOS: SYN+ACK=500 -> 5-частный disorder+badsum -> ACK<500 держит ACK_WIN -> ACK>=500 шлёт PAWS и режет ServerHello.
for shift = 0, 14 do
    local send, state, verdict, dis = connection("normal", shift, false, true)
    assert(verdict == VERDICT_MODIFY and dis.tcp.th_win == 500)
    assert(dis.tcp.options[1].data:byte() == shift, "server scale changed")
    assert(send(false, TH_ACK, string.char(22, 3, 1, 2, 0, 1) .. string.rep("c", 494), nil, 100) == VERDICT_DROP)
    assert(#sent == 5, "expected 5 split parts")
    assert(sent[1].offset == 0 and sent[2].offset == 200 and sent[3].offset == 300 and sent[4].offset == 400 and sent[5].offset == 100)
    assert(sent[5].badsum and #sent[5].payload == 100)
    assert(cut[#cut] == "false", "incoming cutoff missing")
    assert(send(true, TH_SYN + TH_ACK) == VERDICT_MODIFY)
    verdict, dis = send(true, TH_ACK, "", 400)
    assert(verdict == VERDICT_MODIFY and dis.tcp.th_win == math.max(1, math.ceil(512 / (2 ^ shift))))
    sent = {}
    verdict, dis = send(true, TH_ACK, "", 600, 1001)
    assert(verdict == VERDICT_PASS and dis.tcp.th_win == 64000 and state.released)
    local sum, fakes = 0, 0
    for _, packet in ipairs(sent) do
        assert(packet.outgoing)
        sum, fakes = sum + #packet.payload, fakes + 1
        assert(packet.dis.tcp.th_flags == TH_ACK and packet.dis.tcp.th_seq == 1001)
        assert(packet.dis.tcp.th_win == math.max(1, math.floor(65535 / (2 ^ shift))))
        assert(#packet.dis.tcp.options == 3 and packet.dis.tcp.options[3].data == number(200 - 120000) .. number(100))
    end
    assert(sum >= 52224 and sum <= 57344 and fakes > 35)
    sent = {}
    assert(send(true, TH_ACK, string.rep("s", 300), 600, 1001) == VERDICT_DROP)
    assert(#sent == 4 and #sent[1].payload == 92 and #sent[4].payload == 24)
    assert(send(true, TH_SYN + TH_ACK) == VERDICT_PASS, "SYN+ACK reset released window")
end

-- Окно 600 байт округляется вверх по масштабу сервера (ceil).
for shift = 0, 14 do
    local send = connection("small", shift, false, true)
    local verdict, dis = send(true, TH_ACK, "", 300)
    local unit = 2 ^ shift
    assert(verdict == VERDICT_MODIFY and dis.tcp.th_win == math.max(1, math.ceil(600 / unit)))
end

-- Клиент без timestamps: PAWS использует seq + 0x40000000 и пустые опции.
local send, state = connection("normal", 8, false, false)
assert(send(false, TH_ACK, string.rep("a", 500), nil, 100) == VERDICT_DROP)
sent = {}
assert(send(true, TH_ACK, "", 600, 1001) == VERDICT_PASS)
assert(#sent > 35)
for _, p in ipairs(sent) do
    assert(p.dis.tcp.th_seq == (1001 + 0x40000000) % 4294967296 and #p.dis.tcp.options == 0)
end

-- Wrap seq/ack через 2^32.
send, state = connection("normal", 7, false, true, false, 4294967195)
assert(send(false, TH_ACK, string.rep("w", 500), nil, 4294967196) == VERDICT_DROP)
local verdict, dis = send(true, TH_ACK, "", 100)
assert(verdict == VERDICT_MODIFY and dis.tcp.th_win == 4)
sent = {}
verdict = send(true, TH_ACK, "", 400, 1001)
assert(verdict == VERDICT_PASS and state.released and #sent > 35, "ACK wrap not handled")

send = connection("normal", 7, false, true)
assert(send(true, TH_ACK, "", 99) == VERDICT_MODIFY, "backwards ACK released window")
assert(send(true, TH_RST + TH_ACK) == VERDICT_PASS)
assert(send(true, TH_FIN + TH_ACK) == VERDICT_PASS)
fail = true
assert(send(false, TH_ACK, string.rep("a", 500), nil, 100) == VERDICT_PASS, "send failure dropped original")

-- iOS exclude/split.
local _, _, v, d = connection("exclude", 7, true, true)
assert(v == VERDICT_PASS and d.tcp.th_win == 64000 and #sent == 0)
send, state, v = connection("split", 7, true, true)
assert(v == VERDICT_PASS)
send(false, TH_ACK, string.char(22, 3, 3, 0, 8, 1) .. string.rep("h", 7), nil, 100)
sent = {}
assert(send(true, TH_ACK, string.rep("h", 300), nil, 1001) == VERDICT_DROP)
assert(#sent == 4 and #sent[1].payload == 92 and #sent[4].payload == 24)

-- Docker bridge=1 flow_state.
send, state, v = connection("normal", 9, false, true, true)
assert(v == VERDICT_MODIFY)
assert(send(false, TH_ACK, string.rep("a", 500), nil, 100) == VERDICT_DROP)
assert(state.split_done)
sent = {}
assert(send(true, TH_ACK, "", 600, 1001) == VERDICT_PASS and state.released)
for _, p in ipairs(sent) do
    assert(p.dis.ip.ip_src == "192.0.2.1", "private container source leaked")
end
print("OK v4 Lua: scales, wrap, retransmissions, timestamps, iOS, ServerHello chop, NAT")
