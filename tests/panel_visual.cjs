const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
let playwright;
try { playwright = require('playwright-core'); }
catch { playwright = require('/usr/lib/node_modules/playwright-core'); }

let base = (process.argv[2] || 'https://127.0.0.1:8080/nepanel').replace(/\/$/, '');
const output = fs.mkdtempSync(path.join(os.tmpdir(), 'mtproxyl-panel-visual-'));
const errorText = 'Proxy error: ME init incomplete: no live writers for DC groups [-203, -3, -2, -1, 1, 2, 3, 203, -5, -4, 5]. ' + 'x'.repeat(300);
const now = 1791982800;
const points = (metric) => Array.from({ length: 31 }, (_, i) => ({
  ts: now - 1800 + i * 60, v: metric === 'active_users' ? 1 : metric === 'unique_ips' ? (i === 15 ? 7 : 3 + i % 2) : (i === 15 ? 20 : 2 + i % 4),
}));
const initialization = {
  status: 'initializing', degraded: false, current_stage: 'background_init', progress_pct: 71,
  started_at_epoch_secs: now - 60, total_elapsed_ms: 60000, transport_mode: 'middle_proxy',
  me: { status: 'initializing', current_stage: 'background_init', progress_pct: 71,
    init_attempt: 322, retry_limit: 'unlimited', last_error: errorText }, components: [],
};
const wsData = {
  '/v1/runtime/initialization': initialization,
  '/v1/runtime/gates': {},
  '/v1/stats/upstreams': { enabled: true, upstreams: [{ upstream_id: 1, address: '203.0.113.17:1080', route_kind: 'socks5',
    healthy: true, weight: 1, fails: 0, scopes: '', last_check_age_secs: 1, effective_latency_ms: 40, dc: [] }] },
  '/v1/stats/dcs': { middle_proxy_enabled: true, dcs: [{ dc: 7, available_endpoints: 1, available_pct: 100,
    required_writers: 1, alive_writers: 1, coverage_pct: 100, fresh_alive_writers: 1, fresh_coverage_pct: 100,
    floor_min: 1, floor_target: 1, floor_max: 1, rtt_ms: 40, load: 1 }] },
  '/v1/stats/me-writers': { middle_proxy_enabled: false },
  '/v1/stats/minimal/all': { data: { network_path: [] } },
  '/v1/health': { status: 'ok' },
  '/v1/stats/summary': { uptime_seconds: 600, configured_users: 1, connections_total: 100,
    connections_bad_total: 0, current_connections: 2, active_users: 1, total_octets: 1000 },
};
const branding = {
  panel_name: 'Тестовая панель', login_title: 'Личный вход', login_subtitle: 'Сохранённый текст',
  has_background: false, panel_background_mode: 'none', has_panel_background: false,
};
const users = ['short', 'long_username_'.repeat(4), 'other'].map((username, index) => ({
  username, current_connections: index + 1, active_unique_ips: index + 1,
  recent_unique_ips: 0, total_octets: (index + 1) * 123456789, max_unique_ips: 5,
  expiration_rfc3339: '2027-10-08T00:00:00Z',
  links: { tls: [`tg://proxy?server=example.com&port=443&secret=ee${'a'.repeat(32)}${'b'.repeat(20)}`] },
}));

async function mock(page) {
  const mtdd = process.argv.includes('--mtdd') || process.argv.includes('--mtdd-web') || process.argv.includes('--mtdd-direct') || process.argv.includes('--mtdd-versions');
  const engineSwitch = process.argv.includes('--engine-switch');
  const listenIp = process.argv.includes('--listen-ip');
  const state = {
  webDirect: false, webFront: 'nginx', webActions: [],
  engineKind: 'telemt', engineMode: 'manager', engineBlockers: [], engineSwitchPosts: [], engineOperation: null, engineVersionsUnavailable: false, engineVersionPosts: [],
  adTagOverride: null, brandingWait: null, statsWait: null, failBranding: false, writes: [], sockets: [], hold: new Set(), upstreamAddress: '203.0.113.17:1080',
    bindIp: '', ipv6: 'auto', bindPosts: [], globalpingSocks: '', socksPosts: [],
    theme: { theme: 'light', colors: {}, configured: true }, imported: false, panelCheckFails: false,
    warpPatches: [], warp: { enabled: false, mode: 'upstream', proto: 'awg', endpoint: '', location: '', exclude: 'DME',
      mtu: 1280, installed: true, version: '0.16.1-mtproxyl.1', socks_active: false, redirect_active: false, iface_active: false, nft_applied: false,
      cidr_count: 0, socks_port: 2536, redirect_port: 12345, matched_packets: 0, exit: { ip: '', loc: '', colo: '', confirmed: false } },
    panelUpdate: { current_version: '1.3.14', latest_version: 'mtproxyl-panel-v1.3.15', update_available: true },
    vlessActive: '3e2d9d21', vlessEnabled: true, vlessOperation: null, vlessStatusInterrupted: false,
    vlessLinks: [
      { id: '3e2d9d21', name: 'Reality', source: 'manual', host: 'example.org', port: 443,
        security: 'reality', transport: 'tcp', encryption: 'none' },
      { id: '37b35564', name: 'WS', source: 'sub', host: 'example.net', port: 8443,
        security: 'tls', transport: 'ws', encryption: 'none' },
    ],
    vlessSubscription: true, dantePort: 0,
    suspectActions: [],
    suspectStatus: {
      available: true, error: '', enabled: true, fingerprint: true, ban_score: 0, watch_score: 60,
      proxy_protocol: false, blocked: 2, ipblock_enabled: true, total: 2, watched: 1, shadow_banned: 0,
      by_matches: { 3: 1, 2: 1 },
      suspects: [
        { ip: '203.0.113.9', score: 72.4, matches: 3, hits: 9, last_seen: new Date((now - 120) * 1000).toISOString(),
          platform: 'Linux', user: null, shadow_banned: false, watched: true, real_client: false,
          signals: { probe_session: 2, wrong_secret: 1 }, syn: { layout: 'linux' } },
        { ip: '198.51.100.4', score: 58.6, matches: 2, hits: 4, last_seen: new Date((now - 600) * 1000).toISOString(),
          platform: 'Windows', user: 'short', shadow_banned: false, watched: false, real_client: true,
          signals: { port_check: 1, repeat_visits: 1 }, syn: { layout: 'windows' } },
      ],
    } };
  await page.addInitScript(() => localStorage.setItem('mtproxyl-panel-theme', 'light'));
  await page.addInitScript(() => {
    window.__testSockets = [];
    const wrap = (Original) => class extends Original {
      constructor(...args) { super(...args); window.__testSockets.push(this); }
      send(data) { this.__lastSent = data; return super.send(data); }
    };
    let Socket = wrap(window.WebSocket);
    Object.defineProperty(window, 'WebSocket', {
      configurable: true, get: () => Socket, set: (value) => { Socket = wrap(value); },
    });
  });
  await page.route('**/api/**', async (route) => {
    const url = new URL(route.request().url());
    if (route.request().method() !== 'GET') state.writes.push(url.pathname);
    let data = {};
    if (url.pathname.endsWith('/auth/me')) data = { username: 'admin' };
    else if (url.pathname.endsWith('/theme')) {
      if (route.request().method() === 'PUT') state.theme = { ...route.request().postDataJSON(), configured: true };
      data = state.theme;
    }
    else if (url.pathname.endsWith('/panel/update/check')) {
      if (state.panelCheckFails) {
        await route.fulfill({ status: 503, contentType: 'application/json', body: JSON.stringify({ ok: false, error: { message: 'Version service unavailable' } }) }); return;
      }
      data = state.panelUpdate;
    }
    else if (url.pathname.endsWith('/panel/update/releases')) data = { current_version: state.panelUpdate.current_version, releases: [] };
    else if (url.pathname.endsWith('/auto-update/status')) data = null;
    else if (url.pathname.endsWith('/update/status')) data = { phase: 'idle' };
    else if (url.pathname.endsWith('/update/releases')) data = { current_version: '3.5.13', releases: [] };
    else if (url.pathname.endsWith('/panel/settings/appearance')) {
      if (route.request().method() === 'GET') {
        await route.fulfill({ contentType: 'application/zip', body: Buffer.from('PK-test-appearance') }); return;
      }
      assert(route.request().postDataBuffer().length > 0, 'missing archive upload');
      state.imported = true; state.theme = { theme: 'matrix', colors: {}, configured: true };
      data = { theme: state.theme, branding: { ...branding, panel_name: 'Импортированная панель' } };
    }
    else if (url.pathname.endsWith('/theme/custom')) data = null;
    else if (url.pathname.endsWith('/history/storage')) data = {
      traffic: { enabled: false }, fingerprints: { enabled: false },
      limits: { traffic_max_users: 0, fingerprints_max_records: 2000, fingerprints_retention_days: 30 },
    };
    else if (url.pathname.endsWith('/warp/status')) data = { supported: true, status: state.warp };
    else if (url.pathname.endsWith('/warp/scan')) data = { supported: true, scan: null };
    else if (url.pathname.endsWith('/warp/settings')) {
      const patch = route.request().postDataJSON();
      state.warpPatches.push(patch);
      state.warp = { ...state.warp, ...patch };
      data = { supported: true, status: state.warp };
    }
    else if (url.pathname.endsWith('/egress')) data = { supported: false };
    else if (url.pathname.endsWith('/shaping')) data = {
      config: { enabled:false, mode:'manual', channel_mbps:1000, reserve_percent:10, expected_users:10,
        manual_total_mbps:900, manual_ip_mbps:90, profile_exempt:[], ip_exempt:[] },
      rates: { total_bps:900000000, ip_bps:90000000 }, state:{active_ips:1}, available_profiles:[],
    };
    else if (url.pathname.endsWith('/awg/status')) data = { supported: true, status: {
      enabled: true, active: 'ipv6', mtu: 1280, iface: 'mtpawg', tunnel_up: true, awg_installed: true,
      rules: true, handshake_age: 2, rx_bytes: 1000, tx_bytes: 500, egress_ip: '203.0.113.7',
      ipv6: false, me_mode: 'natip', me_disabled: false, engine_mode: 'manager', engine_routed: 'manager',
      order: ['ipv6'], check: { at: now, result: 'ok', error: '' },
      configs: [{ name: 'ipv6', endpoint: '[2001:db8:1234:5678:9abc:def0:1234:5678]:51820',
        endpoint_family: 'ipv6', address: '10.8.0.2/32', obfuscation: true, awg_version: 'AWG 2.0' }],
    } };
    else if (url.pathname.endsWith('/awg/import')) {
      state.awgImport = route.request().postDataJSON();
      data = { output: 'Конфиг сохранён' };
    }
    else if (url.pathname.endsWith('/mtproxyl/status')) {
      // По умолчанию тесты открывают маршруты интеграции с CLI.
      data = { enabled: true, mode: state.engineMode, engine_kind: engineSwitch ? state.engineKind : mtdd ? 'mtdd' : 'telemt' };
      if (state.vlessOperation?.phase === 'running') {
        if (!state.vlessStatusInterrupted) {
          state.vlessStatusInterrupted = true;
          return route.abort('connectionreset');
        }
        state.vlessEnabled = state.vlessOperation.name === 'vless:on';
        state.vlessOperation = { ...state.vlessOperation, phase: 'done', output: 'Выход переключён' };
      }
      if (state.routeOperation?.phase === 'running') {
        if (!state.routeInterrupted) {
          state.routeInterrupted = true;
          return route.abort('connectionreset');
        }
        state.routeOperation.phase = 'done';
      }
      data.operation = state.routeOperation ?? state.engineOperation ?? state.vlessOperation ?? { phase: 'idle' };
    }
    else if (url.pathname.endsWith('/mtproxyl/notifications')) data = { items: [], unread: 0, active: 0, dismissed: 0, max_severity: 'none', checked_at: '2026-12-22T08:00:00Z' };
    else if (url.pathname.endsWith('/mtproxyl/engine/kind/plan')) data = {
      from:state.engineKind, to:url.searchParams.get('kind'), blockers:state.engineBlockers,
      mtdd_channel:state.engineKind==='telemt'?'main':undefined, changes:['Смена carrier на websocket'],
    };
    else if (url.pathname.endsWith('/mtproxyl/engine/kind')) {
      const body=route.request().postDataJSON();
      state.engineSwitchPosts.push(body);
      state.engineKind=body.kind;
      state.engineOperation={phase:'done',name:'engine:kind',output:'Движок сменён'};
      data={...state.engineOperation,phase:'running'};
    }
    else if (url.pathname.endsWith('/mtproxyl/engine/update')) {
      state.engineVersionPosts.push(route.request().postDataJSON());
      data={phase:'done',name:'engine:update',output:'Версия установлена'};
    }
    else if (url.pathname.endsWith('/mtproxyl/engine/versions')) {
      if (state.engineVersionsUnavailable) {
        await route.fulfill({status:503,contentType:'application/json',body:JSON.stringify({ok:false,error:{message:'Не удалось получить версии движка'}})});return;
      }
      data=process.argv.includes('--mtdd-versions') ? {
        current:'main 1.0.1-mtproxyl.1 от 03.12.2026',current_version:'1.0.1-mtproxyl.1',backend:'mtdd',binary:true,supported:true,service:'mtproxyl-mtdd',
        local:['main 1.0.1-mtproxyl.1 от 03.12.2026'],releases:[
          {tag:'main',version:'1.0.1-mtproxyl.1',name:'Последняя стабильная: 1.0.1-mtproxyl.1',date:'2026-12-03'},
          {tag:'dev',version:'dev-abcdef0',name:'Тестовый канал',date:'2026-12-02'},
          {tag:'1.0.1-mtproxyl.1',version:'1.0.1-mtproxyl.1',name:'mtdd 1.0.1-mtproxyl.1',date:'2026-12-03'},
          {tag:'1.0.1',version:'1.0.1',name:'mtdd 1.0.1',date:'2026-12-01'},
          {tag:'1.0.0',version:'1.0.0',name:'mtdd 1.0.0',date:'2026-11-14'},
        ],
      } : {current:state.engineKind==='mtdd'?'1.0.1':'3.5.17',backend:'binary',binary:true,releases:[],local:[],supported:false,reason:'Нет службы движка'};
    }
    else if (url.pathname.endsWith('/mtproxyl/mtdd/suspects')) {
      if (route.request().method() === 'POST') {
        const action = route.request().postDataJSON();
        state.suspectActions.push(action);
        if (action.action === 'block') state.suspectStatus = { ...state.suspectStatus, blocked: state.suspectStatus.blocked + 1 };
      }
      data = state.suspectStatus;
    }
    else if (url.pathname.endsWith('/mtproxyl/mtdd/ad-tag')) {
      if (route.request().method() === 'POST') {
        state.adTagOverride = route.request().postDataJSON().ad_tag;
      } else if (route.request().method() === 'DELETE') {
        state.adTagOverride = null;
      }
      data = { override: Boolean(state.adTagOverride), ad_tag: state.adTagOverride ?? null };
    }
    else if (url.pathname.endsWith('/mtproxyl/mtdd/events')) data = {
      events: [{ id: 2, at: '2026-11-15T10:00:00Z', action: 'user.update', user: 'alice',
                 source: '127.0.0.1', fields: ['enabled'] }],
      next_after: 2, oldest_id: 1, capacity: 256,
    };
    else if (url.pathname.endsWith('/mtproxyl/vless/config/check')) {
      state.checked = route.request().postDataJSON();
      data = { checked: true };
    }
    else if (url.pathname.endsWith('/mtproxyl/vless/config')) {
      state.editor ??= {
        revision:'one', enabled:false, config:{outbounds:[{tag:'vless-out'}],routing:{rules:[]}},
        full:{
          inbounds:[{tag:'dante-in',protocol:'dokodemo-door',listen:'127.0.0.1',port:41100,
            settings:{address:'127.0.0.1',port:1080,network:'tcp'}}],
          outbounds:[{tag:'vless-out',protocol:'vless',settings:{vnext:[{address:'example.org',port:443,users:[{id:'***'}]}]},
            streamSettings:{network:'tcp',security:'tls'}},{tag:'direct',protocol:'freedom'}],
          routing:{rules:[]},
        },
      };
      if (route.request().method() === 'PUT') {
        if (state.stale) {
          return route.fulfill({ status:409, contentType:'application/json',
            body:JSON.stringify({ok:false, error:{code:'config_changed',message:'Конфиг или активная ссылка изменились'}}) });
        }
        state.editor = { ...state.editor, full:route.request().postDataJSON().config, revision:'two' };
      }
      data = state.editor;
    }
    else if (url.pathname.endsWith('/mtproxyl/vless/dante')) {
      state.dantePort = route.request().postDataJSON().port;
      data = { output: 'OK' };
    }
    else if (url.pathname.endsWith('/mtproxyl/vless')) {
      if (state.failVlessOnce) {
        state.failVlessOnce = false;
        return route.abort('connectionreset');
      }
      const links = state.vlessLinks.map((link) => ({ ...link, active: link.id === state.vlessActive }));
      data = {
        enabled: state.vlessEnabled, service: state.vlessEnabled ? 'active' : 'inactive',
        core_version: '26.11.9', socks_port: 41100, dante_port: state.dantePort,
        active: links.find((link) => link.active) ?? links[0],
        links, links_count: links.length, subscription: state.vlessSubscription, watchdog: true,
        hwid: 'a1b2c3d4e5f60718293a4b5c6d7e8f90', hwid_enabled: true,
        sub_ua: 'Happ/3.23.0', sub_notice: 'Выберите приложение поддерживающие передачу HWID устройства',
      };
    }
    else if (/\/mtproxyl\/vless\/(on|off)$/.test(url.pathname)) {
      state.vlessStatusInterrupted = false;
      data = state.vlessOperation = { phase: 'running', name: `vless:${url.pathname.split('/').at(-1)}` };
    }
    else if (/\/mtproxyl\/vless\/links\/[^/]+$/.test(url.pathname) && route.request().method() === 'DELETE') {
      const id = decodeURIComponent(url.pathname.split('/').at(-1));
      state.vlessLinks = state.vlessLinks.filter((link) => link.id !== id);
      if (state.vlessActive === id) state.vlessActive = state.vlessLinks[0]?.id ?? '';
      data = { output: 'Ссылка удалена' };
    }
    else if (url.pathname.endsWith('/mtproxyl/vless/sub') && route.request().method() === 'DELETE') {
      state.vlessLinks = state.vlessLinks.filter((link) => link.source !== 'sub');
      if (!state.vlessLinks.some((link) => link.id === state.vlessActive)) state.vlessActive = state.vlessLinks[0]?.id ?? '';
      state.vlessSubscription = false;
      data = { output: 'Подписка отключена' };
    }
    else if (/\/mtproxyl\/vless\/links\/[^/]+\/use$/.test(url.pathname)) {
      state.vlessActive = decodeURIComponent(url.pathname.split('/').at(-2));
      data = { output: 'Активная ссылка изменена' };
    }
    else if (url.pathname.endsWith('/mtproxyl/vless/test')) data = {
      exit_ip: '203.0.113.25', telegram: 'ok', dc: 'ok', ok: true,
    };
    else if (url.pathname.endsWith('/mtproxyl/mtdd/ips')) data = {
      available: true, online: { seen: 12, active: 5 },
      hour: { seen: 40, active: 18, started_at: now - 3600 },
      day: { seen: 300, active: 120, started_at: now - 86400 },
      week: { seen: 1200, active: 500, started_at: now - 604800 },
      min_bytes: 1048576, collection_started_at: now - 604800,
      relative_error: 0.032, persistent: true, timezone: 'UTC',
    };
    else if (url.pathname.endsWith('/mtproxyl/media')) data = {
      available: true, user_kbps: 20000, total_kbps: 500000,
      download: { user_kbps: 20000, total_kbps: 500000, burst_kib: 512, dcs: [-2, -4] },
      upload: { user_kbps: 10000, total_kbps: 250000, burst_kib: 256, dcs: [] },
    };
    else if (url.pathname.endsWith('/mtproxyl/upstreams') && route.request().method() === 'GET') {
      data = state.routes ?? [];
    }
    else if (url.pathname.includes('/mtproxyl/upstreams') && route.request().method() !== 'GET') {
      assert.equal(url.searchParams.get('async'), '1');
      const action = route.request().method() === 'DELETE' ? 'remove' : url.pathname.endsWith('/toggle') ? 'toggle' : 'add';
      state.routeWrites = (state.routeWrites ?? 0) + 1;
      if (action === 'add') {
        state.newRoute = route.request().postDataJSON();
        state.routes = [{ ...state.newRoute, enabled: true }];
      } else if (action === 'toggle') state.routes[0].enabled = route.request().postDataJSON().enabled;
      else state.routes = [];
      state.routeInterrupted = false;
      data = state.routeOperation = { name: `upstream:${action}`, phase: 'running' };
    }
    else if (url.pathname.endsWith('/mtproxyl/upstreams/overlay')) data = [];
    else if (url.pathname.endsWith('/branding')) {
      if (state.brandingWait) await state.brandingWait;
      if (state.failBranding) {
        await route.fulfill({ status: 503, contentType: 'application/json',
          body: JSON.stringify({ ok: false, error: { message: 'Настройки временно недоступны' } }) });
        return;
      }
      data = state.imported ? { ...branding, panel_name: 'Импортированная панель' } : branding;
    }
    else if (url.pathname.endsWith('/v1/users')) data = state.withQuota
      ? [{ ...users[0], data_quota_bytes: 1e12 }, ...users.slice(1)]
      : users;
    else if (url.pathname.endsWith('/v1/stats/users/quota')) data = {
      users: [{ username: 'short', data_quota_bytes: 1e12, used_bytes: 7e9, last_reset_epoch_secs: now }],
    };
    else if (url.pathname.endsWith('/mtproxyl/users')) {
      if (state.statsWait) await state.statsWait;
      data = users.map((user) => ({ label: user.username, total_bytes: 7e9, ip_history: [] }));
    }
    else if (url.pathname.endsWith('/mtproxyl/expert')) data = [
      {section:'web', key:'web.enabled', type:'bool', default:'false', validator:'bool', description:'Включение WEB', hint:'Настройка MTProxyL', managed:true, current:'true', override:'', has_override:false},
      {section:'web', key:'web.long_poll_seconds', type:'int', default:'25', validator:'range:1:60', description:'Тайм-аут long poll', hint:'1–60', hot_reload:false, override:'', has_override:false},
      {section:'web', key:'web.users', type:'json', default:'[]', validator:'custom:_mtdd_valid_json', description:'Пользователи WEB', hint:'JSON', hot_reload:false, override:'', has_override:false},
    ];
    else if (url.pathname.endsWith('/mtproxyl/web/direct') || url.pathname.endsWith('/mtproxyl/web/frontend')) {
      const body = route.request().postDataJSON();
      state.webActions.push(body);
      if (body.action) state.webDirect = body.action === 'on';
      if (body.choice) state.webFront = body.choice;
      const name = body.action ? `web:direct:${body.action}` : `web:frontend:${body.choice}`;
      state.engineOperation = { phase: 'done', name };
      data = { phase: 'running', name };
    }
    else if (url.pathname.endsWith('/mtproxyl/web')) data = {
      enabled: true, domain: 'web.example.com', hosts: ['web.example.com', 'alt.example.com'],
      hosts_supported: true, secret_mode: 'dd', mtproto_enabled: true,
      owner: 'mtproxyl', front: state.webFront,
      front_title: { nginx: 'nginx', caddy: 'Caddy', haproxy: 'HAProxy' }[state.webFront],
      mtdd_direct_supported: mtdd, mtdd_direct_enabled: state.webDirect, mtdd_direct_active: state.webDirect,
      proxy_mode: 'combined', frontend: 'nginx', layout: 'shared', public_port: 443,
      listen_port: 15080, tls_port: 15444, mtproxy_port: 15443, problems: '', decoy_mode: 'empty',
    };
    else if (url.pathname.endsWith('/mtproxyl/web/params')) data = [
      ...(mtdd ? [
        {key: 'WEB_CARRIERS', validator: 'custom:_validate_web_carriers_setting', desc: 'Носители mtdd по порядку', value: 'websocket,https,webrtc'},
        {key: 'WEB_MTDD_RTC', validator: 'custom:_mtdd_valid_rtc', desc: 'WebRTC для Android', value: '192.0.2.1@0.0.0.0:443,0.0.0.0:3478'},
        {key: 'WEB_MTDD_HTTP2', validator: 'enum:auto,true,false', desc: 'HTTP/2 на встроенном TLS mtdd', value: 'auto'},
      ] : []),
      { key: 'WEB_FRONTEND', validator: 'enum:nginx,haproxy, haproxy-nginx', desc: 'Frontend WEB', value: 'nginx' },
      { key: 'WEB_DOMAIN', validator: 'custom:_validate_web_domain', desc: 'Публичный домен WEB', value: 'web.example.com' },
      { key: 'WEB_HOSTS', validator: 'custom:_validate_web_hosts', desc: 'Дополнительные WEB-домены через запятую', value: 'alt.example.com' },
      { key: 'WEB_DECOY_MODE', validator: 'enum:empty,static_directory,mekodoom,http_upstream', desc: 'Тип сайта-заглушки', value: 'empty' },
      { key: 'WEB_DECOY_SOURCE', validator: 'custom:template', desc: 'Шаблон сайта', value: 'stub' },
      { key: 'WEB_DECOY_RESOLVE', validator: 'enum:never,startup', desc: 'DNS для HTTP-origin', value: 'never' },
    ];
    else if (url.pathname.endsWith('/mtproxyl/mode')) data = { mode: 'manager' };
    else if (url.pathname.endsWith('/mtproxyl/panel-access')) {
      data = { installed: true, listen: '0.0.0.0:8080', port: 8080, base_path: '', username: 'admin', selfmask_enabled: false };
    }
    else if (url.pathname.endsWith('/mtproxyl/settings')) {
      if (process.argv.includes('--availability') && route.request().method() === 'POST') {
        const body = route.request().postDataJSON();
        state.socksPosts.push(body);
        state.globalpingSocks = body.value;
        data = { output: 'OK' };
      } else if (process.argv.includes('--listen-ip') || process.argv.includes('--templates')) {
        if (route.request().method() === 'POST') {
          const body = route.request().postDataJSON();
          state.bindPosts.push(body);
          if (body.key === 'PROXY_IPV6') { state.ipv6 = body.value; data = { output: 'IPv6 сохранён' }; }
          else { state.bindIp = body.value; data = { output: 'IPv4 сохранён' }; }
        } else data = [
          { key: 'PROXY_PORT', validator: 'range:1:65535', description: 'Порт прокси', value: '443', supported: true },
          { key: 'PROXY_BIND_IP', validator: 'custom:_validate_proxy_bind_ip', description: 'Локальный IPv4 для MTProto, WEB и сертификата (80/443); пусто — все IP', value: state.bindIp, supported: true },
          { key: 'PROXY_IPV6', validator: 'enum:auto,true,false', description: 'Поддержка IPv6: true — вкл, false — выкл, auto — по умолчанию (включает IPv6 для движка, фронтенда и фиксов)', value: state.ipv6, supported: true },
        ];
      } else data = [];
    }
    else if (url.pathname.endsWith('/availability/status')) data = { supported: false };
    else if (url.pathname.endsWith('/availability/details')) data = {
      socks: state.globalpingSocks,
      enabled: true, auto_check: true, interval: 15, probes: 5, threshold: 50, history_limit: 100,
      result: {
        percentage: 100, level: 'green', total_probes: 5, success_probes: 5,
        target: 'example.org:443', measurement_id: 'test', checked_at: new Date((now - 60) * 1000).toISOString(),
        probes: [],
      },
      quota: { budget: 500, spent: 5, remaining: 495, reset_in_seconds: 3600, has_token: true },
    };
    else if (url.pathname.endsWith('/availability/history')) data = {
      limit: 100,
      points: Array.from({ length: 8 }, (_, i) => ({
        percentage: 100, level: 'green', total_probes: 5, success_probes: 5,
        target: 'example.org:443', measurement_id: `test-${i}`,
        checked_at: new Date((now - (7 - i) * 300) * 1000).toISOString(),
      })),
    };
    else if (url.pathname.endsWith('/availability/target')) data = {
      override: {}, resolved: { host: 'example.org', port: 443, sni: 'example.org' },
    };
    else if (url.pathname.endsWith('/history')) {
      data = { range: '30m', requested_from_epoch_secs: now - 1800, retention_secs: 7200,
        series: (url.searchParams.get('metric') || '').split(',').map((metric) => ({
          metric, range: '30m', state: 'ready', requested_from_epoch_secs: now - 1800,
          retention_secs: 7200, points: points(metric),
        })) };
    }
    else if (process.argv.includes('--matrix')) {
      return route.fulfill({ status:503, json:{ok:false,error:{message:'Данные временно недоступны'}} });
    }
    await route.fulfill({ contentType: 'application/json', body: JSON.stringify({ ok: true, data }) });
  });
  await page.routeWebSocket(/\/api\/ws$/, (ws) => {
    const socket = { ws, stalled: false, requests: [] };
    state.sockets.push(socket);
    ws.onMessage((message) => {
      const request = JSON.parse(String(message));
      socket.requests.push(request);
      if (socket.stalled) return;
      for (const endpoint of request.endpoints || []) {
        if (state.hold.has(endpoint)) continue;
        let data = wsData[endpoint] ?? null;
        if (endpoint === '/v1/stats/upstreams') data = { ...data, upstreams: data.upstreams.map(u => ({ ...u, address: state.upstreamAddress })) };
        ws.send(JSON.stringify({ type: 'data', endpoint, data, timestamp: now }));
      }
    });
  });
  return state;
}

async function navigate(page, label) {
  const target = () => page.getByRole('link', { name: label, exact: true })
    .or(page.getByRole('menuitem', { name: label, exact: true })).filter({ visible: true });
  let link = target();
  if (!await link.count()) {
    await page.getByRole('button', { name: 'Ещё разделы', exact: true }).filter({ visible: true }).click();
    link = target();
  }
  await link.click();
}

async function checkDirectRoute(page, state, width) {
  await page.goto(`${base}/routes`);
  await page.getByRole('button', { name: 'Добавить маршрут' }).click();
  await page.fill('#r-name', 'wan');
  await page.fill('#r-addr', 'example.org:1080');
  await page.fill('#r-user', 'old');
  await page.fill('#r-pass', 'old!');
  await page.fill('#r-iface', 'eth1');
  await page.fill('#r-scopes', 'me,fetch');
  await page.selectOption('#r-type', 'direct');
  assert.equal(await page.locator('#r-addr, #r-user, #r-pass').count(), 0);
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  await page.screenshot({path: path.join(output, `direct-${width}.png`)});
  await page.getByRole('button', { name: 'Добавить', exact: true }).click();
  await page.locator('#r-name').waitFor({ state: 'hidden' });
  assert.deepEqual(state.newRoute, {
    name: 'wan', type: 'direct', address: '', user: '', password: '',
    weight: 10, iface: 'eth1', scopes: 'me,fetch',
  });
  const row = page.locator('tr').filter({ hasText: 'wan' });
  await row.getByRole('button', { name: 'Выключить' }).click();
  await row.getByRole('button', { name: 'Включить' }).waitFor();
  await row.getByRole('button', { name: 'Удалить' }).click();
  await page.getByRole('button', { name: 'Удалить', exact: true }).last().click();
  await row.waitFor({ state: 'detached' });
  await page.getByRole('button', {name:'Добавить маршрут'}).waitFor();
  assert.equal(state.routeWrites, 3);
  assert.equal(await page.getByText('Failed to fetch', {exact:false}).count(), 0);
  console.log(`direct route ${width}: ok`);
}

async function checkNavigation(page, state, width) {
  await page.clock.install();
  await page.goto(`${base}/runtime`);
  await page.getByText('Последняя ошибка', { exact: true }).waitFor();
  state.sockets.at(-1).ws.send(JSON.stringify({ type: 'error', endpoint: '/v1/runtime/me_quality', error: 'runtime-only-error', timestamp: now }));
  await page.getByText('runtime-only-error', { exact: true }).waitFor();
  state.sockets.at(-1).ws.send('invalid-json');
  const boot = await page.evaluate(() => performance.timeOrigin);
  const upstreamEndpoints = ['/v1/stats/upstreams', '/v1/stats/dcs', '/v1/stats/me-writers', '/v1/stats/minimal/all'];
  upstreamEndpoints.forEach((endpoint) => state.hold.add(endpoint));
  await navigate(page, 'Апстримы и DC');
  await page.getByRole('heading', { name: 'Апстримы и DC', exact: true }).waitFor();
  assert.equal(await page.getByText('runtime-only-error', { exact: true }).count(), 0, 'another page error leaked into upstreams');
  assert(await page.locator('.animate-pulse').count() > 0, 'another page cache hides the loading state');
  state.hold.clear();
  await page.getByRole('button', { name: 'Обновить', exact: true }).click();
  await page.getByText('203.0.113.17:1080', { exact: true }).waitFor();
  await page.getByText('DC 7', { exact: true }).waitFor();
  const before = state.sockets.length;
  for (let i = 0; i < 3; i++) {
    await navigate(page, 'Телеметрия');
    await page.getByText('Последняя ошибка', { exact: true }).waitFor();
    await navigate(page, 'Апстримы и DC');
    await page.getByText('203.0.113.17:1080', { exact: true }).waitFor();
  }
  assert.equal(state.sockets.length, before, 'normal navigation opens extra sockets');
  const old = state.sockets.at(-1);
  old.stalled = true;
  state.upstreamAddress = '203.0.113.18:1080';
  await page.evaluate(() => { window.__lateClose = window.__testSockets.at(-1).onclose; });
  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { configurable: true, value: true });
    document.dispatchEvent(new Event('visibilitychange'));
    Object.defineProperty(document, 'hidden', { configurable: true, value: false });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await page.getByText(state.upstreamAddress, { exact: true }).waitFor({ timeout: 5000 });
  assert(state.sockets.length > before, 'foreground does not restore a stuck socket');
  const restored = state.sockets.length;
  await page.evaluate(() => window.__lateClose(new CloseEvent('close')));
  await page.clock.fastForward(5000);
  assert.equal(state.sockets.length, restored, 'late close of old socket disrupts the new connection');
  state.sockets.at(-1).stalled = true;
  state.upstreamAddress = '203.0.113.19:1080';
  await page.clock.fastForward(20000);
  for (const endpoint of upstreamEndpoints.filter(ep => ep !== '/v1/stats/dcs')) {
    state.sockets.at(-1).ws.send(JSON.stringify({ type: 'data', endpoint, data: wsData[endpoint], timestamp: now }));
  }
  await page.getByText('203.0.113.17:1080', { exact: true }).waitFor();
  await page.clock.fastForward(20000);
  await page.getByText(state.upstreamAddress, { exact: true }).waitFor({ timeout: 5000 });
  state.sockets.at(-1).stalled = true;
  state.upstreamAddress = '203.0.113.20:1080';
  await page.evaluate(() => window.dispatchEvent(new Event('online')));
  await page.getByText(state.upstreamAddress, { exact: true }).waitFor({ timeout: 5000 });
  state.sockets.at(-1).stalled = true;
  state.upstreamAddress = '203.0.113.21:1080';
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true })));
  await page.getByText(state.upstreamAddress, { exact: true }).waitFor({ timeout: 5000 });
  state.upstreamAddress = '203.0.113.22:1080';
  state.sockets.at(-1).ws.close({ code: 1001, reason: 'test reconnect' });
  await page.waitForFunction(() => window.__testSockets.at(-1).readyState === WebSocket.CLOSED);
  await page.clock.fastForward(3500);
  await page.getByText(state.upstreamAddress, { exact: true }).waitFor({ timeout: 5000 });
  state.sockets.at(-1).stalled = true;
  state.upstreamAddress = '203.0.113.23:1080';
  await page.getByRole('button', { name: 'Обновить', exact: true }).click();
  await page.getByText(state.upstreamAddress, { exact: true }).waitFor({ timeout: 5000 });
  await page.screenshot({ path: path.join(output, `upstreams-navigation-${width}.png`), fullPage: true });
  await navigate(page, 'Пользователи');
  await page.waitForFunction(() => document.querySelector('input[placeholder="Поиск пользователей…"]'));
  await page.waitForFunction(() => JSON.parse(window.__testSockets.at(-1).__lastSent || '{}').endpoints?.length === 0);
  assert.equal(await page.evaluate(() => performance.timeOrigin), boot, 'navigation reloaded the page');
  assert.deepEqual(state.writes, [], 'navigation changed server settings');
  console.log(`panel navigation ${width}: ok`);
}

async function checkEnhancements(page, state, width) {
  await page.goto(`${base}/`);
  await page.getByText(/Доступна новая версия панели:/).waitFor();
  await page.getByText('Пик IP за окно', { exact: true }).waitFor();
  const chart = page.getByRole('button', { name: /^Нагрузка за 30 минут\./ });
  await chart.scrollIntoViewIfNeeded();
  const bounds = await chart.boundingBox();
  if (width < 600) await page.touchscreen.tap(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
  else await page.mouse.move(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
  assert((await chart.getAttribute('aria-label')).includes('уникальные IP'), 'missing IP tooltip');
  await page.screenshot({ path: path.join(output, `dashboard-enhancements-${width}.png`), fullPage: true });
  state.panelUpdate.update_available = false;
  await page.goto(`${base}/update`);
  await page.getByText('Установлена последняя версия панели', { exact: true }).waitFor();
  state.panelCheckFails = true;
  await page.reload();
  await page.getByText(/Не удалось проверить версию/).waitFor();
  assert.equal(await page.getByText('Установлена последняя версия панели', { exact: true }).count(), 0);
  state.panelCheckFails = false;
  await page.goto(`${base}/panel-settings`);
  const download = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Скачать оформление', exact: true }).click();
  assert.equal((await download).suggestedFilename(), 'mtproxyl-panel-appearance.zip');
  await page.getByText('Архив оформления сохранён', { exact: true }).waitFor();
  await page.getByLabel('Архив оформления ZIP').setInputFiles({ name: 'appearance.zip', mimeType: 'application/zip', buffer: Buffer.from('PK-test-appearance') });
  await page.getByRole('dialog').getByRole('button', { name: 'Заменить', exact: true }).click();
  await page.getByText('Оформление загружено и сохранено на сервере', { exact: true }).waitFor();
  await page.waitForFunction(() => document.documentElement.dataset.theme === 'matrix');
  await page.evaluate(() => localStorage.clear());
  await page.reload();
  await page.waitForFunction(() => document.documentElement.dataset.theme === 'matrix');
  assert.equal(await page.getByLabel('Название панели', { exact: true }).inputValue(), 'Импортированная панель');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `appearance overflow ${width}`);
  await page.screenshot({ path: path.join(output, `appearance-${width}.png`), fullPage: true });
  console.log(`panel enhancements ${width}: ok`);
}

async function checkAwgIPv6(page, state, width) {
  await page.goto(`${base}/awg`);
  await page.getByText('IPv6 (UDP)', { exact: true }).waitFor();
  await page.getByText('нет, до Telegram идёт IPv4', { exact: true }).waitFor();
  const endpoint = page.getByText('[2001:db8:1234:5678:9abc:def0:1234:5678]:51820 · AWG 2.0', { exact: true });
  await endpoint.waitFor();
  assert(await endpoint.evaluate(el => el.scrollWidth <= el.clientWidth + 1), `IPv6 address clipped at ${width}`);
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `AWG overflow ${width}`);
  const body = '[Interface]\nAddress = 10.8.0.2/32\n[Peer]\nEndpoint = [2001:db8::1]:51820\n';
  await page.locator('input[type="file"]').setInputFiles({ name: 'ipv6-upload.conf', mimeType: 'text/plain', buffer: Buffer.from(body) });
  await page.getByText('Конфиг сохранён', { exact: true }).waitFor();
  assert.deepEqual(state.awgImport, { name: 'ipv6-upload', body });
  assert(!state.writes.some(p => /\/awg\/(enable|disable|order)$/.test(p)), 'import changed the tunnel');
  await page.screenshot({ path: path.join(output, `awg-ipv6-${width}.png`), fullPage: true });
  console.log(`AWG IPv6 ${width}: ok`);
}

async function checkWarpMTU(page, state, width) {
  state.panelUpdate.update_available = false;
  for (const theme of ['light', 'dark', 'parchment']) {
    state.theme.theme = theme;
    await page.goto(`${base}/update`);
    const badge = page.getByText('Установлена последняя версия панели', { exact: true });
    await badge.waitFor();
    const geometry = await badge.evaluate((el) => ({
      boxes: el.getClientRects().length,
      background: getComputedStyle(el).backgroundColor,
      fits: el.scrollWidth <= el.clientWidth + 1,
    }));
    assert.equal(geometry.boxes, 1, 'badge split into overlapping inline backgrounds');
    assert.equal(geometry.background, 'rgba(0, 0, 0, 0)', 'latest-version status has a background');
    assert(geometry.fits, 'badge text overflow');
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `update overflow ${width}`);
    await badge.scrollIntoViewIfNeeded();
    await page.screenshot({ path: path.join(output, `panel-version-${theme}-${width}.png`), fullPage: true });
  }
  await page.goto(`${base}/warp`);
  const mtu = page.getByLabel('MTU туннеля', { exact: true });
  await mtu.waitFor();
  assert.equal(await mtu.inputValue(), '1280');
  for (const value of ['', '0', '999', '1501', '1280.5']) {
    await mtu.fill(value);
    await page.getByRole('button', { name: 'Сохранить', exact: true }).click();
    await page.getByText(/MTU: введите целое число/).waitFor();
    assert.equal(state.warpPatches.length, 0, `invalid MTU saved: ${value}`);
  }
  await mtu.fill('1400');
  const saved = page.waitForResponse(r => r.url().endsWith('/warp/settings') && r.request().method() === 'PUT');
  await page.getByRole('button', { name: 'Сохранить', exact: true }).click();
  await saved;
  await page.waitForFunction(() => document.querySelector('input[type="number"]')?.value === '1400');
  assert.equal(state.warpPatches.at(-1).mtu, 1400);
  assert(!state.writes.some(p => /\/warp\/(apply|enable)$/.test(p)), 'save restarted tunnel');
  const overflow = await page.evaluate(() => ({ width: innerWidth, scroll: document.documentElement.scrollWidth,
    elements: [...document.querySelectorAll('main *')].filter(el => el.getBoundingClientRect().right > innerWidth + 1).slice(0, 12).map(el => `${el.tagName}.${el.className}`) }));
  await page.screenshot({ path: path.join(output, `warp-mtu-${width}.png`), fullPage: true });
  assert(overflow.scroll <= overflow.width + 1, `WARP overflow ${width}: ${JSON.stringify(overflow)}`);
  await mtu.scrollIntoViewIfNeeded();
  await page.screenshot({ path: path.join(output, `warp-mtu-${width}.png`), fullPage: true });
  delete state.warp.mtu;
  await page.reload();
  await page.getByText('Где выходить и через что', { exact: true }).waitFor();
  assert.equal(await page.getByLabel('MTU туннеля', { exact: true }).count(), 0, 'MTU shown for old CLI');
  console.log(`WARP MTU and panel badge ${width}: ok`);
}

async function checkMtddVersions(page,state,width) {
  await page.goto(`${base}/update`);
  await page.getByText(/^Последняя стабильная: 1\.0\.1-mtproxyl\.1/).waitFor();
  await page.getByText('Установлена последняя опубликованная версия',{exact:true}).first().waitFor();
  const row=page.getByText(/^mtdd 1\.0\.1 ·/).locator('../..');
  assert.deepEqual(state.engineVersionPosts,[]);
  await row.getByRole('button',{name:'Поставить',exact:true}).click();
  await page.getByRole('dialog').getByRole('button',{name:'Отмена',exact:true}).click();
  assert.deepEqual(state.engineVersionPosts,[],'cancel installed version');
  await row.getByRole('button',{name:'Поставить',exact:true}).click();
  await page.getByRole('dialog').getByRole('button',{name:'Установить',exact:true}).click();
  await page.waitForTimeout(100);
  assert.deepEqual(state.engineVersionPosts,[{tag:'1.0.1'}]);
  const input=page.getByPlaceholder('Версия mtdd, например 1.0.1; пусто — последняя');
  await input.fill('1.0.0');
  await input.locator('..').getByRole('button',{name:'Поставить',exact:true}).click();
  await page.getByRole('dialog').getByRole('button',{name:'Установить',exact:true}).click();
  await page.waitForTimeout(100);
  assert.deepEqual(state.engineVersionPosts.at(-1),{tag:'1.0.0'});
  await input.fill('');
  await input.locator('..').getByRole('button',{name:'Поставить',exact:true}).click();
  await page.getByRole('dialog').getByRole('button',{name:'Установить',exact:true}).click();
  await page.waitForTimeout(100);
  assert.deepEqual(state.engineVersionPosts.at(-1),{tag:'latest'});
  assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth+1),`mtdd versions overflow ${width}`);
  await page.screenshot({path:path.join(output,`mtdd-versions-${width}.png`),fullPage:true});
  console.log(`mtdd versions ${width}: ok`);
}

async function checkEngineSwitch(page, state, width) {
  await page.goto(`${base}/update`);
  const card=page.getByRole('region',{name:'Смена движка'});
  await card.getByRole('button',{name:'Сменить на mtdd',exact:true}).click();
  const dialog=page.getByRole('dialog');
  await dialog.getByText('Смена carrier на websocket',{exact:true}).waitFor();
  assert.deepEqual(state.engineSwitchPosts,[], 'preview submitted a switch');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth+1), `engine dialog overflow ${width}`);
  await page.screenshot({path:path.join(output, `engine-switch-dialog-${width}.png`)});
  await dialog.getByRole('button',{name:'Отмена',exact:true}).click();
  assert.deepEqual(state.engineSwitchPosts,[], 'cancel submitted a switch');
  await card.getByRole('button',{name:'Сменить на mtdd',exact:true}).click();
  const channel=dialog.getByLabel('Сборка mtdd');
  await channel.waitFor();
  assert.equal(await channel.inputValue(), 'main');
  await channel.selectOption('version');
  const version=dialog.getByLabel('Версия mtdd');
  await version.fill('bad');
  assert(await dialog.getByRole('button',{name:'Подтвердить переключение'}).isDisabled());
  await version.fill('1.0.3');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth+1), 'mtdd channel overflow');
  if(width===360) await channel.selectOption('dev');
  if(width===768) await channel.selectOption('main');
  const target={kind:'mtdd',mtdd_channel:width===360?'dev':width===768?'main':'1.0.3',confirm:true};
  await dialog.getByRole('button',{name:'Подтвердить переключение',exact:true}).click();
  await card.getByRole('button',{name:'Сменить на telemt',exact:true}).waitFor();
  assert.deepEqual(state.engineSwitchPosts,[target]);
  state.engineBlockers=['Включён режим супер эксперта'];
  await card.getByRole('button',{name:'Сменить на telemt',exact:true}).click();
  await dialog.getByText(state.engineBlockers[0],{exact:true}).waitFor();
  assert(await dialog.getByRole('button',{name:'Подтвердить переключение',exact:true}).isDisabled());
  assert.equal(state.engineSwitchPosts.length,1);
  await dialog.getByRole('button',{name:'Отмена',exact:true}).click();
  state.engineBlockers=[];
  await card.getByRole('button',{name:'Сменить на telemt',exact:true}).click();
  await dialog.getByRole('button',{name:'Подтвердить переключение',exact:true}).click();
  await card.getByRole('button',{name:'Сменить на mtdd',exact:true}).waitFor();
  assert.deepEqual(state.engineSwitchPosts,[target,{kind:'telemt',confirm:true}]);
  state.engineVersionsUnavailable=true;
  await page.reload();
  await card.getByRole('button',{name:'Сменить на mtdd',exact:true}).waitFor();
  await page.getByText(/Не удалось получить версии движка/).waitFor();
  await card.screenshot({path:path.join(output, `engine-switch-${width}.png`)});
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth+1), `engine card overflow ${width}`);
  state.engineMode='reanimator';
  await page.reload();
  await page.getByRole('heading',{name:'Версия движка',exact:true}).waitFor();
  assert.equal(await card.count(),0,'engine switch shown in Reanimator');
  console.log(`panel engine switch ${width}: ok`);
}

async function checkWeb(page, state, width) {
  await page.goto(`${base}/web`);
  await page.getByText('web.example.com, alt.example.com', { exact: true }).waitFor();
  const portLines = await page.getByText(/WEB :15080/).evaluate((element) => {
    const start = element.textContent.indexOf(':15080');
    const range = document.createRange();
    range.setStart(element.firstChild, start);
    range.setEnd(element.firstChild, start + 6);
    return range.getClientRects().length;
  });
  assert.equal(portLines, 1, `WEB port broken across lines at ${width}px`);
  const decoy = page.getByLabel('Тип сайта-заглушки WEB');
  await decoy.selectOption('static_directory');
  await page.getByText('WEB_DECOY_SOURCE', { exact: true }).waitFor();
  await decoy.selectOption('mekodoom');
  await page.getByText(/Сайт Selfmask сохранится/).waitFor();
  assert.equal(await page.getByText('WEB_DECOY_SOURCE', { exact: true }).count(), 0);
  const field = page.getByText('WEB_HOSTS', { exact: true }).locator('../..').locator('input');
  assert.equal(await field.inputValue(), 'alt.example.com');
  await field.fill('alt.example.com,other.example.com');
  assert.equal(await field.inputValue(), 'alt.example.com,other.example.com');
  await page.getByText('DNS для HTTP-origin', { exact: true }).locator('../..').locator('select').selectOption('startup');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `WEB overflow ${width}`);
  assert.deepEqual(state.writes, [], 'WEB wrote settings before save');
  assert.equal(await page.getByText(/TypeError:/).count(), 0);
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.screenshot({ path: path.join(output, `web-${width}.png`), fullPage: true });
  console.log(`panel WEB ${width}: ok`);
}

async function checkAvailability(page, width, state) {
  await page.goto(`${base}/availability`);
  await page.getByRole('heading', { name: 'История доступности', exact: true }).waitFor();
  await page.getByText('Хранить проверок', { exact: true }).waitFor();
  await page.evaluate(() => document.querySelector('button[aria-label="Свернуть историю доступности"]')?.click());
  await page.getByRole('button', { name: 'Развернуть историю доступности', exact: true }).waitFor();
  assert.equal(await page.getByText('Хранить проверок', { exact: true }).count(), 0, 'history controls visible when collapsed');
  await page.reload();
  await page.getByRole('button', { name: 'Развернуть историю доступности', exact: true }).waitFor();
  assert.equal(await page.getByText('Хранить проверок', { exact: true }).count(), 0, 'collapsed state not persisted');
  await page.getByRole('button', { name: 'Развернуть историю доступности', exact: true }).click();
  await page.getByText('Хранить проверок', { exact: true }).waitFor();
  const toggle = page.getByRole('button', { name: /SOCKS5 для Globalping/ });
  await toggle.click();
  const address = page.getByLabel('Адрес SOCKS5 на сервере');
  const enable = page.getByRole('button', { name: 'Включить SOCKS5' });
  await address.fill('192.0.2.1:1080');
  assert(await enable.isDisabled(), 'remote SOCKS accepted');
  await address.fill('127.0.0.1:65536');
  assert(await enable.isDisabled(), 'invalid SOCKS port accepted');
  await address.fill('127.0.0.1:1080');
  await enable.click();
  const disable = page.getByRole('button', { name: 'Отключить SOCKS5' });
  await disable.waitFor();
  await page.reload();
  await toggle.click();
  assert.equal(await address.inputValue(), '127.0.0.1:1080');
  await address.fill('[::1]:9050');
  await Promise.all([
    page.waitForResponse(r => r.url().endsWith('/availability/details') && r.request().method() === 'GET'),
    page.getByRole('button', { name: 'Сохранить SOCKS5' }).click(),
  ]);
  await disable.click();
  await enable.waitFor();
  assert.deepEqual(state.socksPosts, ['127.0.0.1:1080', '[::1]:9050', ''].map(value => ({ key: 'AVAILABILITY_SOCKS', value })));
  assert.equal(await address.inputValue(), '');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `availability overflow ${width}`);
  await page.screenshot({ path: path.join(output, `availability-${width}.png`), fullPage: true });
  console.log(`panel availability ${width}: ok`);
}

async function checkSettings(page, state, width) {
  let release;
  state.brandingWait = new Promise((resolve) => { release = resolve; });
  await page.goto(`${base}/panel-settings`);
  await page.getByText('Загрузка настроек панели…', { exact: true }).waitFor();
  assert.equal(await page.locator('#panel-name').count(), 0, 'default form shown before loading');
  release();
  state.brandingWait = null;
  await page.waitForFunction(() => document.querySelector('#panel-name')?.value === 'Тестовая панель');
  assert.equal(await page.locator('#login-title').inputValue(), branding.login_title);
  assert.equal(await page.locator('#login-subtitle').inputValue(), branding.login_subtitle);
  await page.locator('#panel-name').fill('Черновик');
  assert.equal(await page.locator('#panel-name').inputValue(), 'Черновик');
  await page.screenshot({ path: path.join(output, `settings-${width}.png`), fullPage: true });
  state.failBranding = true;
  await page.reload();
  await page.getByRole('button', { name: 'Повторить загрузку', exact: true }).waitFor();
  assert.equal(await page.locator('#panel-name').count(), 0, 'editable defaults shown after error');
  state.failBranding = false;
  await page.getByRole('button', { name: 'Повторить загрузку', exact: true }).click();
  await page.waitForFunction(() => document.querySelector('#panel-name')?.value === 'Тестовая панель');
  assert.deepEqual(state.writes, [], 'settings changed during loading test');
  console.log(`panel settings ${width}: ok`);
}

async function checkUsers(page, state, width) {
  state.withQuota = true;
  let release;
  state.statsWait = new Promise((resolve) => { release = resolve; });
  await page.goto(`${base}/users`);
  const table = page.locator('table').first();
  if (width < 1024) {
    await page.getByText('short', { exact: true }).filter({ visible: true }).waitFor();
    release();
    state.statsWait = null;
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `mobile users overflow at ${width}`);
  } else {
    const row = table.locator('tbody tr').filter({ has: page.getByRole('link', { name: 'short', exact: true }) });
    await row.waitFor();
    const widths = () => table.locator('thead th').evaluateAll((cells) => cells.map((cell) => cell.getBoundingClientRect().width));
    const initial = await widths();
    release();
    state.statsWait = null;
    await page.waitForFunction(() => [...document.querySelectorAll('tbody tr')].some((row) =>
      row.querySelector('a')?.textContent === 'short' && row.children[5].textContent !== '-'), null, { timeout: 2000 });
    assert.deepEqual(await widths(), initial, 'columns changed after statistics loaded');
    await page.getByPlaceholder('Поиск пользователей…').fill('short');
    assert.equal(await table.locator('tbody tr').count(), 1);
    assert.deepEqual(await widths(), initial, 'columns changed after filtering');
    await page.getByPlaceholder('Поиск пользователей…').fill('');
    await table.getByText('Активные IP', { exact: true }).click();
    assert.deepEqual(await widths(), initial, 'columns changed after sorting');
    await table.getByText('Соединения', { exact: true }).click();
    assert.deepEqual(await widths(), initial, 'columns changed after sorting connections');
    const overflowing = await table.locator('th, td').evaluateAll((cells) =>
      cells.filter((cell) => cell.scrollWidth > cell.clientWidth + 1).map((cell) => cell.textContent));
    assert.deepEqual(overflowing, [], 'table cell content overflows');
    const links = row.locator('button[title="TLS"], button[title="t.me"], button[title="WEB"]');
    const tops = await links.evaluateAll((buttons) => buttons.map((button) => button.getBoundingClientRect().top));
    assert.equal(tops.length, 3);
    assert(Math.max(...tops) - Math.min(...tops) < 1, 'links wrap unexpectedly');
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `users page overflow at ${width}`);
  }
  // При заданной квоте рядом с переносом и созданием появляется третье действие.
  const bar = page.getByRole('group', { name: 'Действия с пользователями' });
  const reset = bar.getByRole('button', { name: /^Сброс/ });
  await reset.waitFor();
  for (const w of width === 390 ? [320, 393, 640, width] : [width]) {
    await page.setViewportSize({ width: w, height: 1100 });
    const labels = await bar.locator('button').evaluateAll(buttons => buttons.map(button => {
      const label = [...button.querySelectorAll('span')].find(el => el.getClientRects().length);
      const text = document.createRange();
      text.selectNodeContents(label);
      const box = button.getBoundingClientRect();
      return { label: label.innerText, lines: text.getClientRects().length,
        fits: button.scrollWidth <= button.clientWidth + 1 && box.left >= 0 && box.right <= innerWidth + 1 };
    }));
    assert.equal(labels.length, 3, 'missing user action with quotas');
    assert.deepEqual(labels.filter(item => item.lines !== 1 || !item.fits), [], `user action labels at ${w}px`);
    assert(await page.getByRole('searchbox', { name: 'Поиск пользователей' }).evaluate(el => el.clientWidth >= 240),
      `user search squeezed at ${w}px`);
  }
  const writes = state.writes.length;
  await reset.click();
  const dialog = page.getByRole('dialog');
  await dialog.getByText('Сброс всех квот', { exact: true }).waitFor();
  await dialog.getByRole('button', { name: 'Отмена' }).click();
  await dialog.waitFor({ state: 'hidden' });
  assert.equal(state.writes.length, writes, 'quota reset without confirmation');
  state.withQuota = false;
  await page.screenshot({ path: path.join(output, `users-${width}.png`), fullPage: true });
  console.log(`panel users ${width}: ok`);
}

async function checkLayout(page, width) {
  await page.goto(`${base}/runtime`);
  const label = page.getByText('Последняя ошибка', { exact: true });
  await label.waitFor();
  const row = label.locator('..').locator('..');
  const layout = await row.evaluate((element) => {
    const [label, value] = element.children;
    const a = label.getBoundingClientRect(), b = value.getBoundingClientRect();
    const card = element.parentElement.getBoundingClientRect();
    return { labelWidth: a.width, labelHeight: a.height, valueTop: b.top, labelBottom: a.bottom,
      right: b.right, cardRight: card.right, scroll: element.scrollWidth, client: element.clientWidth };
  });
  assert(layout.labelWidth > 100 && layout.labelHeight < 45, `label collapsed at ${width}: ${JSON.stringify(layout)}`);
  assert(layout.valueTop >= layout.labelBottom, `error overlaps label at ${width}`);
  assert(layout.right <= layout.cardRight + 1 && layout.scroll <= layout.client + 1, `error overflows at ${width}`);
  const card = page.getByRole('heading', { name: 'Инициализация ME', exact: true }).locator('..').locator('..');
  const rows = await card.evaluate((element) => [...element.children].slice(1).map((row) => {
    const label = row.firstElementChild.getBoundingClientRect();
    return { labelWidth: label.width, scroll: row.scrollWidth, client: row.clientWidth };
  }));
  for (const row of rows) assert(row.labelWidth > 55 && row.scroll <= row.client + 1, `ME row overflows at ${width}`);
  await page.screenshot({ path: path.join(output, `runtime-${width}.png`), fullPage: true });

  await page.goto(`${base}/`);
  const chart = page.getByRole('button', { name: /^Нагрузка за 30 минут\./ });
  await chart.waitFor();
  await chart.scrollIntoViewIfNeeded();
  const bounds = await chart.boundingBox();
  if (width < 600) await page.touchscreen.tap(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
  else await page.mouse.move(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
  const markers = chart.locator(':scope > span[aria-hidden="true"]');
  await page.waitForFunction(() => [...document.querySelectorAll('[role="button"]')]
    .some((element) => element.getAttribute('aria-label')?.includes(': соединения')));
  const dimensions = await markers.evaluateAll((elements) => elements.map((element) => {
    const rect = element.getBoundingClientRect();
    return { width: rect.width, height: rect.height };
  }));
  assert.equal(dimensions.length, 6, `selection markers missing at ${width}`);
  for (const marker of dimensions) assert(Math.abs(marker.width - marker.height) < 0.1, `ellipse at ${width}`);
  assert(dimensions.filter((marker) => marker.width === 10).length === 3, `selection size changed at ${width}`);
  await chart.press('ArrowLeft');
  await chart.press('Escape');
  assert.equal(await markers.count(), 3, `selection did not clear at ${width}`);
  await chart.click({ position: { x: bounds.width / 2, y: bounds.height / 2 } });
  await page.screenshot({ path: path.join(output, `load-${width}.png`), fullPage: true });
  console.log(`panel visual ${width}: ok`);
}

async function checkDante(page, state, width) {
  state.vlessEnabled = false;
  state.failVlessOnce = true;
  await page.goto(`${base}/vless`);
  const editor = page.getByRole('button', { name:/Редактировать конфиг Xray/ });
  await editor.click();
  const field = page.getByLabel('Исходящий IP · sendThrough');
  const json = page.getByLabel('Полный конфиг Xray · JSON');
  const full = JSON.parse(await json.inputValue());
  assert.equal(full.inbounds[0].settings.port,1080);
  assert.equal(full.outbounds[0].settings.vnext[0].users[0].id,'***');
  assert.equal(full.outbounds[1].protocol,'freedom');
  await field.fill('192.0.2.15');
  const text = await json.inputValue();
  assert.equal(JSON.parse(text).outbounds[0].sendThrough,'192.0.2.15');
  await json.fill('{');
  const save = page.getByRole('button', {name:'Сохранить конфиг'});
  assert(await save.isDisabled());
  await json.fill(text);
  await page.getByRole('button', {name:'Проверить в Xray'}).click();
  await page.getByText(/Xray принял конфигурацию/).waitFor();
  assert.equal(state.checked.revision,'one');
  assert.deepEqual(state.checked.config.inbounds,full.inbounds);
  assert.equal(state.editor.full.outbounds[0].sendThrough,undefined);
  await save.click();
  await page.getByText(/Сохранено. Настройки применятся/).waitFor();
  assert.equal(state.editor.full.outbounds[0].sendThrough,'192.0.2.15');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  await page.screenshot({path:path.join(output, `xray-editor-${width}.png`),fullPage:true});
  state.stale = true;
  await field.fill('198.51.100.18');
  await save.click();
  await page.getByText(/Конфиг или активная ссылка изменились/).waitFor();
  assert.equal(await field.inputValue(),'198.51.100.18');
  await editor.click();
  await editor.click();
  assert.equal(await field.inputValue(),'198.51.100.18');
  await page.getByRole('button', {name:'Загрузить заново'}).click();
  await page.getByRole('button', {name:'Загрузить',exact:true}).click();
  await page.waitForFunction(() => document.querySelector('#vless-bind')?.value === '192.0.2.15');
  await editor.click();
  await page.getByLabel('Порт Dante').fill('65536');
  const bridge = page.getByRole('button', { name: 'Выбрать мост' });
  assert(await bridge.isDisabled());
  await page.getByLabel('Порт Dante').fill('1081');
  await bridge.click();
  await page.getByText('127.0.0.1:1081', { exact: false }).waitFor();
  assert.equal(state.dantePort, 1081);
  assert.equal(await page.getByText(/Разрешить переход с ME/).count(), 0);
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  await page.screenshot({path: path.join(output, `dante-${width}.png`)});
  await page.getByRole('button', { name: 'Вернуть локальный SOCKS5' }).click();
  await page.getByText(/Разрешить переход с ME/).waitFor();
  assert.equal(state.dantePort, 0);
  console.log(`Dante ${width}: ok`);
}

async function checkVless(page, width) {
  await page.goto(`${base}/vless`);
  await page.getByRole('heading', { name: 'Telegram через VLESS', exact: true }).waitFor();
  await page.getByText('example.org:443', { exact: false }).first().waitFor();
  for (const [action, label] of [['Выключить', 'Выключение VLESS'], ['Включить', 'Включение VLESS']]) {
    await page.getByRole('button', { name: action, exact: true }).click();
    await page.getByText(`${label}…`, { exact: true }).waitFor();
    await page.getByText('Выход переключён', { exact: true }).waitFor();
    assert.equal(await page.getByText('Failed to fetch', { exact: false }).count(), 0);
  }
  await page.getByRole('button', { name: 'Проверить', exact: true }).click();
  await page.getByText('203.0.113.25', { exact: false }).waitFor();
  const wsRow = page.locator('tr').filter({ hasText: 'WS' });
  await wsRow.getByRole('button', { name: 'Использовать', exact: true }).click();
  await page.getByText('Активная ссылка изменена', { exact: true }).waitFor();
  await page.getByText('example.net:8443', { exact: false }).first().waitFor();
  await page.waitForFunction(() => !document.body.innerText.includes('203.0.113.25'));
  assert.equal(await page.getByText('203.0.113.25', { exact: false }).count(), 0,
    'старый выходной IP остался после смены ссылки');

  await page.getByLabel('Выбрать Reality', { exact: true }).check();
  await page.getByLabel('Выбрать WS', { exact: true }).check();
  await page.getByText('Выбрано: 2', { exact: true }).waitFor();
  await page.getByRole('button', { name: 'Удалить выбранные', exact: true }).click();
  const removeDialog = page.getByRole('dialog');
  await removeDialog.getByText('Удалить выбранные ссылки', { exact: true }).waitFor();
  await removeDialog.getByRole('button', { name: 'Удалить', exact: true }).click();
  await page.getByText('Удалено ссылок: 2', { exact: true }).waitFor();
  await page.waitForFunction(() => !document.body.innerText.includes('example.org:443')
    && !document.body.innerText.includes('example.net:8443'));
  await page.getByText('Ссылок нет.', { exact: true }).waitFor();
  assert.equal(await page.getByText('example.org:443', { exact: false }).count(), 0,
    'удалённая ссылка осталась в таблице');
  assert.equal(await page.getByText('example.net:8443', { exact: false }).count(), 0,
    'удалённая ссылка подписки осталась в таблице');

  await page.getByRole('button', { name: 'Отключить и удалить ссылки', exact: true }).click();
  const subDialog = page.getByRole('dialog');
  await subDialog.getByText('Отключить подписку', { exact: true }).waitFor();
  await subDialog.getByRole('button', { name: 'Отключить и удалить', exact: true }).click();
  await page.getByText('Подписка отключена, ссылки подписки удалены', { exact: true }).waitFor();
  await page.waitForFunction(() => !document.body.innerText.includes('example.net:8443'));
  await page.getByText('Ссылок нет.', { exact: true }).waitFor();
  assert.equal(await page.getByText('example.net:8443', { exact: false }).count(), 0,
    'ссылка подписки осталась после отключения');

  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `vless overflow ${width}`);
  await page.screenshot({ path: path.join(output, `vless-${width}.png`), fullPage: true });
  console.log(`panel vless ${width}: ok`);
}

async function checkMtdd(page, state, width) {
  await page.goto(`${base}/mtdd-suspects`);
  await page.getByRole('heading', { name: 'Подозрительные адреса (mtdd)', exact: true }).waitFor();
  await page.getByText('203.0.113.9', { exact: false }).waitFor();
  await page.getByText(/Уже в «Блокировке IP» от этой страницы: 2/).waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `suspects overflow ${width}`);
  await page.getByRole('button', { name: 'Заблокировать', exact: true }).first().click();
  await page.getByText(/попадут в «Блокировку IP»/).waitFor();
  await page.getByRole('button', { name: 'Заблокировать', exact: true }).last().click();
  await page.getByText('Адреса добавлены', { exact: true }).waitFor();
  assert.deepEqual(state.suspectActions.at(-1), { action: 'block', score: 60 }, 'block action payload');
  await page.getByText(/Уже в «Блокировке IP» от этой страницы: 3/).waitFor();
  await page.screenshot({ path: path.join(output, `mtdd-suspects-${width}.png`), fullPage: true });

  await page.goto(`${base}/mtdd-events`);
  await page.getByRole('heading', { name: 'Журнал движка (mtdd)', exact: true }).waitFor();
  await page.getByText('Изменён пользователь', { exact: true }).waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `mtdd events overflow ${width}`);
  await page.screenshot({ path: path.join(output, `mtdd-events-${width}.png`), fullPage: true });

  await page.goto(`${base}/proxy-settings`);
  await page.getByText('Временный рекламный тег', { exact: true }).waitFor();
  await page.getByLabel('Новый тег (32 hex)').fill('abcdefabcdefabcdefabcdefabcdefab');
  await page.getByRole('button', { name: 'Подменить', exact: true }).click();
  await page.getByText(/Сейчас действует подмена/).waitFor();
  assert.equal(state.adTagOverride, 'abcdefabcdefabcdefabcdefabcdefab', 'ad tag override payload');
  await page.getByRole('button', { name: 'Вернуть тег из настроек', exact: true }).click();
  await page.waitForFunction(() => !document.body.innerText.includes('Сейчас действует подмена'));
  assert.equal(state.adTagOverride, null, 'ad tag reset payload');

  await page.goto(`${base}/mtdd-ips`);
  await page.getByRole('heading', { name: 'Уникальные IP (mtdd)', exact: true }).waitFor();
  await page.getByText('Онлайн сейчас', { exact: true }).waitFor();
  await page.getByText('1200', { exact: true }).waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `mtdd ips overflow ${width}`);
  await page.screenshot({ path: path.join(output, `mtdd-ips-${width}.png`), fullPage: true });
  console.log(`panel mtdd ${width}: ok`);
}

async function checkListenIp(page, state, width) {
  await page.goto(`${base}/proxy-settings`);
  const row = page.getByText('PROXY_BIND_IP', { exact: true }).locator('../..');
  await row.getByRole('textbox').waitFor();
  assert.deepEqual(state.writes, [], 'loading settings changed bind IP');
  await row.getByRole('textbox').fill('203.0.113.12');
  await page.getByText(/DNS доменов должен вести на выбранный IPv4/).waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `listen IP overflow ${width}`);
  if (width < 1024) {
    await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
    const save = await page.getByRole('button', {name: /Сохранить/}).boundingBox();
    const nav = await page.getByRole('navigation', {name:'Основные разделы'}).boundingBox();
    assert(save && nav && (nav.width > width / 2 ? save.y + save.height <= nav.y + 1 : save.x >= nav.x + nav.width), `save button under navigation ${width}`);
  }
  await page.screenshot({path: path.join(output, `listen-ip-${width}.png`), fullPage:true});
  await page.getByRole('button', {name: /Сохранить/}).click();
  await page.getByRole('dialog').getByRole('button', {name: 'Применить', exact: true}).click();
  await page.getByText(/Сохранено настроек: 1/).waitFor();
  assert.deepEqual(state.bindPosts, [{key:'PROXY_BIND_IP',value:'203.0.113.12'}]);
  await page.reload();
  await row.getByRole('textbox').waitFor();
  assert.equal(await row.getByRole('textbox').inputValue(), '203.0.113.12');
  await row.getByRole('textbox').fill('');
  await page.getByRole('button', {name: /Сохранить/}).click();
  await page.getByRole('dialog').getByRole('button', {name: 'Применить', exact: true}).click();
  await page.getByText(/Сохранено настроек: 1/).waitFor();
  assert.deepEqual(state.bindPosts.at(-1), {key:'PROXY_BIND_IP',value:''});
  const v6row = page.getByText('PROXY_IPV6', { exact: true }).locator('../..');
  await v6row.getByRole('combobox').selectOption('true');
  await page.getByText(/Zapret2 и SYN-лимитер перезапустятся/).waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `ipv6 setting overflow ${width}`);
  await page.getByRole('button', {name: /Сохранить/}).click();
  await page.getByRole('dialog').getByRole('button', {name: 'Применить', exact: true}).click();
  await page.getByText(/Сохранено настроек: 1/).waitFor();
  assert.deepEqual(state.bindPosts.at(-1), {key:'PROXY_IPV6',value:'true'});
  await page.screenshot({path: path.join(output, `ipv6-settings-${width}.png`), fullPage:true});
  console.log(`panel listen IP + IPv6 ${width}: ok`);
}

async function checkMtddDirect(page, width) {
  const endpoint = '/v1/stats/dcs';
  const previous = wsData[endpoint];
  wsData[endpoint] = { middle_proxy_enabled: false, dcs: [] };
  try {
    await page.goto(`${base}/`);
    await page.getByText('mtdd работает', { exact: true }).waitFor();
    assert.equal(await page.getByText(/Покрытие дата-центров/).count(), 0);
    assert.equal(await page.getByText(/Без писателей:/).count(), 0);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `mtdd direct overflow ${width}`);
    await page.screenshot({ path: path.join(output, `mtdd-direct-${width}.png`), fullPage: true });
    const mixed = { middle_proxy_enabled: true, dcs: [{ dc: -2, rtt_ms: 0,
      alive_writers: 0, required_writers: 1, available_pct: 0, coverage_pct: 0 }] };
    wsData[endpoint] = mixed;
    await page.reload();
    await page.getByText('Покрытие дата-центров 0%', { exact: true }).waitFor();
    assert(await page.getByText('Без писателей: DC -2', { exact: true }).count());
    console.log(`panel mtdd direct/mixed ${width}: ok`);
  } finally { wsData[endpoint] = previous; }
}

async function checkSelfmask(page, width) {
  const writes = [];
  let operation = { phase: 'idle' };
  let failVerification = false;
  const status = { enabled: false, domain: 'old.example.org', site_source: 'stub',
    site_dir: '/var/www/example-mask', backend_port: 8444, cert_mode: 'letsencrypt',
    auto_renew: false, nginx_conf: '/opt/example/nginx.conf', nginx_conf_exists: false,
    nginx_custom_enabled: false, nginx_custom_active: false, cert_found: false,
    pq_nginx_active: false, front: 'nginx', front_title: 'nginx' };
  const params = [
    { key: 'SELFMASK_DOMAIN', value: status.domain, validator: 'custom:domain', description: 'Домен сайта-заглушки' },
    { key: 'SELFMASK_CERT_MODE', value: 'letsencrypt', validator: 'enum:letsencrypt,selfsigned,external', description: 'Тип сертификата' },
    { key: 'SELFMASK_SITE_SOURCE', value: 'stub', validator: 'custom:template', description: 'Источник сайта' },
  ];
  const reply = (route, data, code = 200) => route.fulfill({ status: code, json: { ok: true, data } });
  await page.route('**/api/mtproxyl/status', route => reply(route, { enabled: true, mode: 'manager', operation }));
  await page.route('**/api/mtproxyl/selfmask', route => reply(route, status));
  await page.route('**/api/mtproxyl/selfmask/params', route => {
    if (route.request().method() === 'POST') {
      const change = route.request().postDataJSON();
      writes.push(change.key);
      params.find(p => p.key === change.key).value = change.value;
      if (change.key === 'SELFMASK_DOMAIN') status.domain = change.value;
      if (change.key === 'SELFMASK_CERT_MODE') status.cert_mode = change.value;
      return reply(route, { output: 'Сохранено' });
    }
    return reply(route, params);
  });
  await page.route('**/api/mtproxyl/selfmask/apply', route => {
    writes.push('apply');
    const name = 'selfmask:apply';
    status.enabled = true;
    status.nginx_conf_exists = true;
    status.cert_found = true;
    status.pq_nginx_active = !failVerification;
    operation = failVerification
      ? { phase: 'failed', name, error: 'Selfmask не прошёл проверку', output: 'Локальная заглушка недоступна' }
      : { phase: 'done', name, output: 'Selfmask настроен' };
    return reply(route, { phase: 'running', name }, 202);
  });
  await page.goto(`${base}/selfmask`);
  await page.getByText('SELFMASK_DOMAIN', { exact: true }).locator('../..').locator('input').fill('mask.example.org');
  const certMode = page.getByText('SELFMASK_CERT_MODE', { exact: true }).locator('../..').locator('select');
  await certMode.selectOption('external');
  await page.getByText(/Сертификат обновляет владелец узла/).waitFor();
  await certMode.selectOption('selfsigned');
  const template = page.getByText('SELFMASK_SITE_SOURCE', { exact: true }).locator('../..').locator('select');
  await template.selectOption('mekodoom');
  await page.getByText(/При установке сервер скачает/).waitFor();
  assert.equal(await template.inputValue(), 'mekodoom');
  await page.getByRole('button', { name: 'Сохранить и применить', exact: true }).click();
  await page.getByText('Selfmask настроен', { exact: true }).waitFor();
  assert.deepEqual(writes, ['SELFMASK_DOMAIN', 'SELFMASK_CERT_MODE', 'SELFMASK_SITE_SOURCE', 'apply']);
  failVerification = true;
  await page.getByRole('button', { name: 'Применить', exact: true }).click();
  await page.getByText('Selfmask не прошёл проверку', { exact: true }).waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `Selfmask overflow ${width}`);
  await page.screenshot({ path: path.join(output, `selfmask-${width}.png`), fullPage: true });
  console.log(`panel Selfmask ${width}: ok`);
}

async function checkZapret2(page, width) {
  const budgetParams = ['IN', 'OUT'].map((direction) => ({
    key: `ZAPRET2_V3_${direction}_BYTES`, value: '12288', validator: 'range:0:1048576',
    description: `Бюджет v3 ${direction === 'IN' ? 'клиент → сервер' : 'сервер → клиент'}, байт (0 — без потолка)`,
  }));
  let zapret2 = { applied: true, service_active: true, profile: 'v1', v6_supported: true, port: 9443, instances: [],
    v2_win: '768', v2_len: '256', v2_release_at: '1400', ios: 'split', ios_mss: '92',
    ios_bypass_supported: true, v3_hold: '500', v3_total: '2560', v3_chop: '92', v3_other_fragment: 'on',
    v31_hold: '500', v31_total: '3584', v31_seg: '1280', v31_chop: '0', v31_sh_limit: '2048',
    v31_other_fragment: 'off', v31_nots: 'badack', v31_shortch: '0', v31_in_bytes: '4096', v31_out_bytes: '8192',
    v31_fb: width === 360 ? undefined : width === 390 ? '1' : '0', v31_fb_fail: '3', v31_fb_stall: '5000', v31_fb_grace: '2000', v31_fb_fwin: '120000',
    v31_fb_ttl: '1800', v31_fb_burst: '3', v31_fb_bwin: '7100', v31_fb_win: '6100', v31_fb_mid: '32000',
    v31_fb_bmid: '2', v31_fb_reset: '66000',
    v4_win: '500', v4_ack_win: '512', v4_split: '92', v4_release: '8192',
    v4_in_bytes: '15360', v4_out_bytes: '15360', v4_total_min: '2560', v4_total_max: '2560' };
  let operation = { phase: 'idle' };
  let entries = [];
  let changes = [];
  let old = false;
  const reply = (route, data, status = 200) => route.fulfill({ status, json: { ok: true, data } });
  await page.route('**/api/mtproxyl/status', (route) =>
    reply(route, { enabled: true, mode: width < 600 ? 'reanimator' : 'manager', operation }));
  await page.route('**/api/mtproxyl/nft', (route) => reply(route, {
    nft: { enabled: true, mode: 'smart_dec2026', service_active: true, port: 443 }, ios_fix_v1: { enabled: false },
    ios_fix_v2: { enabled: false }, meko_opt: { applied: false }, params: budgetParams,
    zapret2: old ? { applied: true, service_active: true, profile: 'v2' } : zapret2,
  }));
  await page.route('**/api/mtproxyl/nft/zapret2/exclusions', (route) => reply(route, entries));
  await page.route('**/api/mtproxyl/nft/zapret2', (route) => {
    const change = route.request().postDataJSON();
    changes.push(change);
    if (change.action === 'profile') zapret2.profile = change.profile;
    if (change.action === 'settings') zapret2.v2_release_at = String(change.release_at);
    if (change.action === 'ios') { zapret2.ios = change.ios; zapret2.ios_mss = String(change.mss); }
    if (change.action === 'v4') {
      zapret2.v4_win = String(change.win); zapret2.v4_ack_win = String(change.ack_win);
      zapret2.v4_split = String(change.len); zapret2.v4_release = String(change.release_at);
      zapret2.v4_in_bytes = String(change.in_bytes); zapret2.v4_out_bytes = String(change.out_bytes);
      zapret2.v4_total_min = String(change.total_min); zapret2.v4_total_max = String(change.total_max);
    }
    if (change.action === 'v3.1') {
      zapret2.v31_hold = String(change.hold); zapret2.v31_total = String(change.total);
      zapret2.v31_seg = String(change.seg); zapret2.v31_chop = String(change.chop);
      zapret2.v31_sh_limit = String(change.sh_limit); zapret2.v31_other_fragment = change.other_fragment;
      zapret2.v31_nots = change.nots; zapret2.v31_shortch = String(change.shortch);
      zapret2.v31_in_bytes = String(change.in_bytes); zapret2.v31_out_bytes = String(change.out_bytes);
      zapret2.v31_fb = String(change.fb); zapret2.v31_fb_fail = String(change.fb_fail);
      zapret2.v31_fb_stall = String(change.fb_stall); zapret2.v31_fb_grace = String(change.fb_grace);
      zapret2.v31_fb_fwin = String(change.fb_fwin); zapret2.v31_fb_ttl = String(change.fb_ttl);
      zapret2.v31_fb_burst = String(change.fb_burst); zapret2.v31_fb_bwin = String(change.fb_bwin);
      zapret2.v31_fb_win = String(change.fb_win); zapret2.v31_fb_mid = String(change.fb_mid);
      zapret2.v31_fb_bmid = String(change.fb_bmid); zapret2.v31_fb_reset = String(change.fb_reset);
    }
    if (change.action === 'v3') {
      zapret2.v3_hold = String(change.hold);
      zapret2.v3_total = String(change.total);
      zapret2.v3_chop = String(change.chop);
      zapret2.v3_other_fragment = change.other_fragment;
    }
    if (change.action === 'add') entries = ['192.0.2.0/24'];
    if (change.action === 'remove') entries = [];
    if (change.action === 'instance-add') {
      zapret2.instances.push({ port: change.port, profile: change.profile, service_active: false });
    }
    if (change.action === 'instance-start' || change.action === 'instance-stop') {
      zapret2.instances.find((instance) => instance.port === change.port).service_active = change.action === 'instance-start';
    }
    if (change.action === 'instance-remove') {
      zapret2.instances = zapret2.instances.filter((instance) => instance.port !== change.port);
    }
    const name = `nft:zapret2:${change.action}`;
    operation = { phase: 'done', name };
    return reply(route, { phase: 'running', name }, 202);
  });

  await page.goto(`${base}/nft`);
  const parameters = page.getByRole('button', { name: 'Настройки: Zapret2', exact: true });
  await parameters.click();
  for (const parameter of budgetParams) {
    const row = page.getByText(parameter.key, { exact: true }).locator('../..');
    assert.equal(await row.locator('input').inputValue(), '12288');
  }
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `queue budgets overflow ${width}`);
  await page.screenshot({ path: path.join(output, `zapret2-budgets-${width}.png`), fullPage: true });
  await parameters.click();
  await page.getByRole('button', { name: 'Zapret2 v2', exact: true }).click();
  await page.locator('button[aria-pressed=true]').filter({ hasText: 'Zapret2 v2' }).waitFor();
  const release = page.getByRole('group', { name: 'Параметры Zapret2 v2', exact: true }).getByLabel('Порог освобождения окна, байт');
  await release.fill('1500');
  await page.getByRole('button', { name: 'Сохранить параметры v2' }).click();
  await page.getByRole('button', { name: 'Сохранить параметры v2', disabled: true }).waitFor();
  await page.getByLabel('Режим обработки').selectOption('normal');
  await page.getByLabel('MSS для iOS, байт').fill('96');
  await page.getByRole('button', { name: 'Сохранить режим iOS' }).click();
  await page.getByLabel('IPv4-адрес или подсеть').fill('192.0.2.7/24');
  await page.getByRole('button', { name: 'Добавить исключение' }).click();
  const remove = page.getByRole('button', { name: 'Убрать исключение 192.0.2.0/24' });
  await remove.waitFor();
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `Zapret2 overflow ${width}`);
  await page.screenshot({ path: path.join(output, `zapret2-${width}.png`), fullPage: true });
  await remove.click();
  await page.getByText('Список пуст.', { exact: true }).waitFor();
  await page.getByRole('button', { name: 'Zapret2 v3 (ios+all)', exact: true }).click();
  await page.locator('button[aria-pressed=true]').filter({ hasText: 'Zapret2 v3' }).waitFor();
  await page.getByRole('group', { name: 'Параметры Zapret2 v3', exact: true }).getByLabel('Окно SYN+ACK, байт').fill('600');
  await page.getByLabel('Фрагмент ответа, байт').fill('96');
  await page.getByLabel('Фрагментация ответа для остальных устройств').uncheck();
  await page.getByRole('button', { name: 'Сохранить параметры v3', exact: true }).click();
  await page.getByRole('button', { name: 'Сохранить параметры v3', exact: true, disabled: true }).waitFor();
  await page.getByLabel('Режим обработки').waitFor();
  await page.getByText(/exclude и split оставляют фрагментацию/).waitFor();
  assert.equal(await page.getByLabel('MSS для iOS, байт').count(), 0, 'iOS MSS hidden in v3');
  const iosMode = page.getByLabel('Режим обработки');
  await iosMode.selectOption('bypass');
  const saveMode = page.getByRole('button', { name: 'Сохранить режим iOS' });
  await Promise.all([
    page.waitForResponse((response) => response.url().endsWith('/api/mtproxyl/nft/zapret2') && response.status() === 202),
    saveMode.click(),
  ]);
  assert.deepEqual(changes, [
    { action: 'profile', profile: 'v2' },
    { action: 'settings', win: 768, len: 256, release_at: 1500 },
    { action: 'ios', ios: 'normal', mss: 96 },
    { action: 'add', entry: '192.0.2.7/24' },
    { action: 'remove', entry: '192.0.2.0/24' },
    { action: 'profile', profile: 'v3' },
    { action: 'v3', hold: 600, total: 2560, chop: 96, other_fragment: 'off' },
    { action: 'ios', ios: 'bypass', mss: 96 },
  ]);
  await page.getByRole('button', { name: 'Zapret2 v3.1 (по умолчанию)', exact: true }).click();
  await page.locator('button[aria-pressed=true]').filter({ hasText: 'Zapret2 v3.1' }).waitFor();
  assert.equal(await page.getByLabel('MSS для iOS, байт').count(), 0, 'iOS MSS hidden in v3.1');
  const v31 = page.getByRole('group', { name: 'Параметры Zapret2 v3.1', exact: true });
  assert.equal(await v31.getByLabel('Адаптивный fallback SYN-лимитер (fb)').isChecked(), width === 390);
  await v31.getByLabel('Окно SYN+ACK (hold), байт', { exact: true }).fill('600');
  await v31.getByLabel('Метод без TCP Timestamps (nots)').selectOption('badseq');
  await page.getByRole('button', { name: 'Сохранить параметры v3.1', exact: true }).click();
  await page.getByRole('button', { name: 'Сохранить параметры v3.1', exact: true, disabled: true }).waitFor();
  assert.deepEqual(changes.slice(-2), [
    { action: 'profile', profile: 'v3.1' },
    { action: 'v3.1', hold: 600, total: 3584, seg: 1280, chop: 0, sh_limit: 2048,
      other_fragment: 'off', nots: 'badseq', shortch: 0, in_bytes: 4096, out_bytes: 8192,
      fb: width === 390 ? 1 : 0, fb_fail: 3, fb_stall: 5000, fb_grace: 2000, fb_fwin: 120000, fb_ttl: 1800,
      fb_burst: 3, fb_bwin: 7100, fb_win: 6100, fb_mid: 32000, fb_bmid: 2, fb_reset: 66000 },
  ]);
  const instances = page.getByRole('region', { name: 'Дополнительные экземпляры Zapret2' });
  await instances.getByLabel('Публичный TCP-порт').fill('10443');
  assert.equal(await instances.getByLabel('Профиль', { exact: true }).inputValue(), 'v3.1');
  await instances.getByLabel('Профиль', { exact: true }).selectOption('v5');
  await instances.getByRole('button', { name: 'Добавить' }).click();
  await instances.getByRole('button', { name: 'Запустить' }).click();
  await instances.getByText(':10443 · v5 · работает', { exact: true }).waitFor();
  await instances.getByRole('button', { name: 'Остановить' }).click();
  await instances.getByText(':10443 · v5 · остановлен', { exact: true }).waitFor();
  await instances.getByRole('button', { name: 'Удалить' }).click();
  await instances.getByText(':10443 · v5 · остановлен', { exact: true }).waitFor({ state: 'hidden' });
  assert.deepEqual(changes.slice(-4), [
    { action: 'instance-add', port: 10443, profile: 'v5' },
    { action: 'instance-start', port: 10443 },
    { action: 'instance-stop', port: 10443 },
    { action: 'instance-remove', port: 10443 },
  ]);
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `Zapret2 v3.1 overflow ${width}`);
  await page.screenshot({ path: path.join(output, `zapret2-v31-${width}.png`), fullPage: true });
  await page.getByRole('button', { name: 'Zapret2 v6', exact: true }).click();
  await page.locator('button[aria-pressed=true]').filter({ hasText: 'Zapret2 v6' }).waitFor();
  await page.getByText('Профиль v6 работает одинаково', { exact: false }).waitFor();
  assert.equal(await iosMode.count(), 0);
  assert.equal(await v31.count(), 0);
  assert.deepEqual(changes.at(-1), { action: 'profile', profile: 'v6' });
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'Zapret2 v6 overflow');
  await page.screenshot({ path: path.join(output, 'zapret2-v6-' + width + '.png'), fullPage: true });
  await page.getByRole('button', { name: 'Zapret2 v4 (экспериментальный)', exact: true }).click();
  await page.locator('button[aria-pressed=true]').filter({ hasText: 'Zapret2 v4' }).waitFor();
  const v4 = page.getByRole('group', { name: 'Параметры Zapret2 v4 (экспериментальный)', exact: true });
  await v4.getByLabel('Окно SYN+ACK (HOLD_WIN), байт', { exact: true }).fill('1600');
  await v4.getByLabel('Целевое окно ACK (ACK_WIN), байт', { exact: true }).fill('600');
  await v4.getByLabel('Бюджет клиент → сервер, байт').fill('20000');
  await page.getByRole('button', { name: 'Сохранить параметры v4', exact: true }).click();
  await page.getByRole('button', { name: 'Сохранить параметры v4', exact: true, disabled: true }).waitFor();
  assert.deepEqual(changes.slice(-2), [
    { action: 'profile', profile: 'v4' },
    { action: 'v4', win: 1600, ack_win: 600, len: 92, release_at: 8192,
      in_bytes: 20000, out_bytes: 15360, total_min: 2560, total_max: 2560 },
  ]);
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `Zapret2 v4 overflow ${width}`);
  await page.screenshot({ path: path.join(output, `zapret2-v4-${width}.png`), fullPage: true });
  await page.getByRole('button', { name: 'Zapret2 v3 (ios+all)', exact: true }).click();
  await page.locator('button[aria-pressed=true]').filter({ hasText: 'Zapret2 v3' }).waitFor();
  zapret2.ios = 'exclude';
  delete zapret2.ios_bypass_supported;
  delete zapret2.v6_supported;
  delete zapret2.v3_other_fragment;
  await page.reload();
  await iosMode.waitFor();
  assert.equal(await page.getByRole('button', { name: /Zapret2 v6/ }).count(), 0);
  assert.equal(await iosMode.locator('option[value="bypass"]').count(), 0, 'unsupported bypass hidden');
  assert.equal(await page.getByLabel('Фрагментация ответа для остальных устройств').count(), 0, 'unsupported toggle hidden');
  old = true;
  await page.reload();
  await page.getByText('Для управления профилями и исключениями нужен MTProxyL 1.8.8 или новее.').waitFor();
  await page.getByRole('button', { name: 'Остановить', exact: true }).waitFor();
  console.log(`panel Zapret2 ${width}: ok`);
}

(async () => {
  let server;
  if (process.argv[2] === '--dist') {
    const dist = path.resolve(__dirname, '../mtproxyl-panel/dist');
    assert(fs.existsSync(path.join(dist, 'index.html')), 'build frontend before running the visual test');
    const types = { '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.woff2': 'font/woff2' };
    server = http.createServer((request, response) => {
      const requested = path.resolve(dist, `.${new URL(request.url, 'http://localhost').pathname}`);
      if (!requested.startsWith(`${dist}${path.sep}`) && requested !== dist) {
        response.writeHead(403).end();
        return;
      }
      const file = fs.existsSync(requested) && fs.statSync(requested).isFile() ? requested : path.join(dist, 'index.html');
      response.setHeader('Content-Type', types[path.extname(file)] || 'text/html');
      fs.createReadStream(file).pipe(response);
    });
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    base = `http://127.0.0.1:${server.address().port}`;
  }
  let browser;
  try {
    browser = await playwright.chromium.launch({ executablePath: process.env.CHROMIUM_PATH || '/usr/bin/chromium', args: ['--no-sandbox'] });
    for (const width of [1440, 360, 390, 768]) {
      const context = await browser.newContext({ ignoreHTTPSErrors: true, hasTouch: width < 600, viewport: { width, height: 1100 } });
      try {
        const page = await context.newPage();
        const errors = [];
        page.on('pageerror', (error) => errors.push(error.message));
        const state = await mock(page);
        if (process.argv.includes('--users')) await checkUsers(page, state, width);
        else if (process.argv.includes('--overview')) await require('./panel_overview.cjs')(page,state,width,base);
        else if (process.argv.includes('--templates')) await require('./panel_templates.cjs')(page,width,base,output);
        else if (process.argv.includes('--builder')) await require('./panel_builder.cjs')(page,width,base,output);
        else if (process.argv.includes('--changes')) await require('./panel_changes.cjs')(page,width,base,output);
        else if (process.argv.includes('--doctor')) await require('./panel_doctor.cjs')(page,width,base,output);
        else if (process.argv.includes('--certs')) await require('./panel_certs.cjs')(page,width,base,output);
        else if (process.argv.includes('--notifications')) await require('./panel_notifications.cjs')(page,width,base,output);
        else if (process.argv.includes('--workload')) await require('./panel_workload.cjs')(page,state,width,base);
        else if (process.argv.includes('--config-editor')) await require('./panel_config.cjs')(page,width,base);
        else if (process.argv.includes('--availability-guards')) await require('./panel_availability.cjs')(page,width,base);
        else if (process.argv.includes('--matrix')) await require('./panel_matrix.cjs')(page,state,width,base);
        else if (process.argv.includes('--layout-a11y')) await require('./panel_accessibility.cjs')(page,state,width,base);
        else if (process.argv.includes('--updates')) await require('./panel_updates.cjs')(page,state,width,base,navigate);
        else if (process.argv.includes('--actions')) await require('./panel_actions.cjs')(page,state,width,base,navigate);
        else if (process.argv.includes('--lifecycle')) await require('./panel_lifecycle.cjs')(page,state,width,base,navigate);
        else if (process.argv.includes('--listen-ip')) await checkListenIp(page,state,width);
        else if (process.argv.includes('--mtdd-versions')) await checkMtddVersions(page,state,width);
        else if (process.argv.includes('--engine-switch')) await checkEngineSwitch(page,state,width);
        else if (process.argv.includes('--mtdd-direct')) await checkMtddDirect(page, width);
        else if (process.argv.includes('--selfmask')) await checkSelfmask(page, width);
        else if (process.argv.includes('--zapret2')) await checkZapret2(page, width);
        else if (process.argv.includes('--awg-ipv6')) await checkAwgIPv6(page, state, width);
        else if (process.argv.includes('--mtdd-web')) {
          await checkWeb(page, state, width);
          const carriersRow = page.getByText('WEB_CARRIERS', {exact:true}).locator('../..');
          await carriersRow.getByText('Транспорты WEB по порядку', {exact:true}).waitFor();
          assert.equal(await carriersRow.locator('input').count(), 0, 'mtdd WEB_CARRIERS should use toggles, not text input');
          assert.equal(await carriersRow.getByRole('switch').count(), 3, 'mtdd WEB_CARRIERS switches');
          assert(await carriersRow.getByRole('switch', { name: /WebSocket нужен/ }).isDisabled());
          assert(await carriersRow.getByRole('button', { name: 'Поднять https выше' }).isDisabled());
          await carriersRow.getByRole('button', { name: 'Поднять webrtc выше' }).click();
          await carriersRow.getByRole('button', { name: 'Поднять webrtc выше' }).click();
          await carriersRow.getByText('1. webrtc').waitFor();
          await carriersRow.getByRole('switch', { name: 'Убрать webrtc из списка транспортов' }).click();
          await carriersRow.getByRole('button', { name: 'Поднять https выше' }).click();
          await carriersRow.getByText('1. https').waitFor();
          await carriersRow.getByRole('switch', { name: 'Убрать websocket из списка транспортов' }).click();
          assert(await carriersRow.getByRole('switch', { name: /Должен остаться хотя бы один транспорт/ }).isDisabled());
          await carriersRow.getByRole('switch', { name: 'Включить webrtc' }).click();
          await carriersRow.getByText('1. websocket').waitFor();
          const rtcInput = page.getByText('WEB_MTDD_RTC', {exact:true}).locator('../..').locator('input');
          await rtcInput.fill('off');
          await carriersRow.getByText('Чтобы WebRTC заработал, укажите адрес в WEB_MTDD_RTC ниже.').waitFor();
          await rtcInput.fill('192.0.2.1@0.0.0.0:443,0.0.0.0:3478');
          assert.equal(await carriersRow.getByText('Чтобы WebRTC заработал, укажите адрес в WEB_MTDD_RTC ниже.').count(), 0);
          await page.getByText('WEB_MTDD_RTC', {exact:true}).waitFor();
          await page.getByText('WEB_MTDD_HTTP2', {exact:true}).waitFor();
          await page.getByText('Встроенный TLS mtdd', {exact:true}).waitFor();
          await page.getByText('web.long_poll_seconds', {exact:true}).waitFor();
          assert(await page.getByText('web.enabled', {exact:true}).locator('../../..').getByRole('switch').isDisabled());
          await page.getByRole('button', { name: 'Включить прямой режим' }).click();
          await page.getByRole('button', { name: 'Включить', exact: true }).click();
          await page.getByRole('button', { name: 'Отключить прямой режим' }).waitFor();
          const holder = page.getByRole('combobox', { name: 'Сервер заглушки' });
          assert.equal(await holder.inputValue(), 'nginx');
          assert.equal(await holder.locator('option').count(), 3);
          await holder.selectOption('haproxy');
          await page.getByRole('button', { name: 'Сменить', exact: true }).click();
          await page.getByText('Порт 443 принимает mtdd. Сервер заглушки — HAProxy.').waitFor();
          assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), `WEB direct overflow ${width}`);
          await page.screenshot({path:path.join(output, `mtdd-web-${width}.png`), fullPage:true});
          await page.getByRole('button', { name: 'Отключить прямой режим' }).click();
          await page.getByRole('button', { name: 'Отключить', exact: true }).click();
          await page.getByRole('button', { name: 'Включить прямой режим' }).waitFor();
          assert.deepEqual(state.webActions, [{ action: 'on' }, { choice: 'haproxy' }, { action: 'off' }]);
          console.log(`WEB direct panel ${width}: ok`);
        }
        else if (process.argv.includes('--mtdd')) { await checkMtdd(page, state, width); await checkVless(page, width); }
        else if (process.argv.includes('--warp-mtu')) await checkWarpMTU(page, state, width);
        else if (process.argv.includes('--web')) await checkWeb(page, state, width);
        else if (process.argv.includes('--availability')) await checkAvailability(page, width, state);
        else if (process.argv.includes('--enhancements')) await checkEnhancements(page, state, width);
        else if (process.argv.includes('--dante')) await checkDante(page, state, width);
        else if (process.argv.includes('--routes')) await checkDirectRoute(page, state, width);
        else if (process.argv.includes('--navigation')) await checkNavigation(page, state, width);
        else {
          await checkLayout(page, width);
          await checkSettings(page, state, width);
          await checkUsers(page, state, width);
          await checkVless(page, width);
        }
        assert.deepEqual(errors, [], `browser errors at ${width}`);
      } finally { await context.close(); }
    }
    console.log(`Screenshots: ${output}`);
  } finally {
    if (browser) await browser.close();
    if (server) await new Promise((resolve) => server.close(resolve));
  }
})().catch((error) => { console.error(error); process.exitCode = 1; });
