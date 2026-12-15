VERDICT_PASS, VERDICT_DROP = 0, 1
TH_FIN, TH_SYN, TH_RST, TH_ACK, TCP_KIND_TS = 1, 2, 4, 16, 8
bitand = require("bit").band
function deepcopy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = deepcopy(v) end
    return out
end
function find_tcp_option(opts, kind)
    for i, opt in ipairs(opts) do if opt.kind == kind then return i end end
end

dofile(arg[1])
local sent, fail
function rawsend_dissect_segmented(d, dis)
    assert(#sent == 0 and d.dis == dis)
    sent[1] = deepcopy(dis)
    return not fail
end
function rawsend_payload_segmented(d, data, offset)
    assert(#sent == 1 and data == "\0" and offset == 0)
    assert(d.ifout == "eth0" and d.fwmark == 42 and d.tcp_mss == 1300)
    sent[2] = d.dis
    return true
end

local function run(flags, outgoing, ts, ipv6)
    sent = {}
    local options = {{kind=2}, {kind=3}, {kind=4}}
    if ts then options[4] = {kind=8, data=ts} end
    local dis = {tcp={th_flags=flags, th_seq=987, th_ack=112, th_win=12345, options=options}}
    if not ipv6 then dis.ip = {ip_id=50000} end
    local verdict = seq0({}, {dis=dis, outgoing=outgoing, ifout="eth0", fwmark=42, tcp_mss=1300})
    assert(dis.tcp.th_flags == flags and dis.tcp.options == options)
    return verdict
end
for _, flags in ipairs({2, 16, 24, 19, 22, 4, 1}) do
    assert(run(flags, true) == VERDICT_PASS and #sent == 0)
end
assert(run(18, false) == VERDICT_PASS and #sent == 0)
fail = true
assert(run(18, true) == VERDICT_PASS and #sent == 1)
fail = false
for _, flags in ipairs({18, 82}) do
    for _, ts in ipairs({false, "short", "12345678"}) do
        assert(run(flags, true, ts) == VERDICT_DROP and #sent == 2)
        assert(sent[1].ip.ip_id == 50000 and sent[2].ip.ip_id == 7464)
        local a, b = sent[1].tcp, sent[2].tcp
        assert(a.th_flags == flags and b.th_flags == 16 and #a.options >= 3)
        assert(a.th_seq == b.th_seq and a.th_ack == b.th_ack and a.th_win == b.th_win)
        local o = b.options
        if ts == "12345678" then
            assert(#o == 3 and o[1].kind == 1 and o[2].kind == 1 and o[3].kind == 8 and o[3].data == ts)
        else
            assert(#o == 0)
        end
    end
end
assert(run(18, true, false, true) == VERDICT_DROP and not sent[2].ip)
print("OK Zapret2 v6 Lua")
