import catalog from './installCatalog.json';

export type Draft = Record<string, string[]>;
export const options = catalog.options;
export type Option = typeof options[number];
export const sensitive = (name: string) => ['--secret', '--user', '--ad-tag', '--tgbot-token'].includes(name);

export function fromBasic(fields: Record<string, string>): Draft {
  const values: Draft = {};
  for (const [k,v] of Object.entries(fields)) {
    if (k !== 'fix' && v) values['--' + k] = [v];
  }
  if (fields.mode === 'reanimator') {
    delete values['--engine'];
    delete values['--proxy-mode'];
    values['--target'] = ['mtdd'];
  }
  if (fields['selfmask-cert']) {
    values['--mask'] = ['on'];
    values['--selfmask'] = [fields.sni || ''];
  }
  if (fields['proxy-mode'] !== 'mtproto') {
    values['--web-layout'] = [fields.port && fields.port !== '443' ? 'split' : 'shared'];
  }
  const zapret = fields.fix.startsWith('v');
  values['--zapret2'] = [zapret ? fields.fix : 'no'];
  values['--syn-limiter'] = [zapret ? 'off' : fields.fix];
  return values;
}

export function suggestions({ name, hint }: Option) {
  if (name === '--mtdd-tune') return catalog.tune.map(k => k + '=');
  if (name === '--user') return [];
  if (name === '--web-carriers') return ['https,websocket','websocket,https','websocket,https,webrtc','https-lanes,websocket-lanes'];
  return hint.split('|').filter(v => /^[a-z][a-z0-9.-]*$/.test(v));
}

function quote(s: string) {
  return /^[a-zA-Z0-9_.,:/@=+-]+$/.test(s) ? s : "'" + s.split("'").join("'\\''") + "'";
}

export function expertCommand(values: Draft, aliases: Record<string,string>) {
  const get = (name: string) => values['--' + name]?.[0] || '';
  const branch = get('branch') || 'main';
  const version = get('version');
  const mode = get('mode') || 'manager';
  const engine = get('engine').toLowerCase();
  const proxy = get('proxy-mode').toLowerCase();
  const hasWeb = ['web','combined'].includes(proxy) || /^(yes|true|y|да|on)$/i.test(get('web'));
  const check = (invalid: unknown, reason: string) => { if (invalid) throw new Error(reason); };
  check(!/^[a-zA-Z0-9][a-zA-Z0-9._/-]*$/.test(branch) || /\.\.|\/\/|\/$/.test(branch), 'Проверьте имя ветки.');
  check(version && !/^v?\d+(\.\d+){1,3}$/.test(version), 'Пример версии MTProxyL — 1.8.32.');
  check(!['manager','reanimator'].includes(mode), '--mode принимает manager или reanimator.');
  check(engine && !['mtdd','binary','bin','бинарник','docker','контейнер'].includes(engine), 'Проверьте --engine.');
  check(proxy && !['mtproto','web','combined'].includes(proxy), 'Проверьте --proxy-mode.');
  check(mode === 'reanimator' && (get('target').toLowerCase() !== 'mtdd' || engine || (proxy && proxy !== 'mtproto')),
    'Для Реаниматора задайте --target mtdd и очистите --engine. Доступен только MTProto.');
  check(mode !== 'reanimator' && get('target'), '--target используется только в Реаниматоре.');
  const direct = /^(yes|true|on)$/i.test(get('mtdd-web-direct'));
  const own = /^(yes|true|on)$/i.test(get('mtdd-own-tls'));
  check(mode === 'manager' && engine !== 'mtdd' && Object.keys(values).some(k => k.startsWith('--mtdd-') && values[k].some(Boolean)),
    'Для параметров mtdd в Manager укажите --engine mtdd.');
  check(own && (!get('selfmask') || proxy === 'web' || (hasWeb && !direct)),
    'Для своего TLS нужны Selfmask и MTProto. Вместе с WEB включите --mtdd-web-direct.');
  check(direct && (!hasWeb || get('web-layout') === 'split' || [get('port'), get('web-port')].some(p => p && p !== '443')),
    'Для прямого WEB/TLS нужны WEB и общий порт 443.');
  check(hasWeb && !get('web-domain') && !get('selfmask'), 'Для WEB нужен --web-domain или --selfmask.');
  check(get('selfmask-cert') === 'external' && (!get('selfmask') || !get('selfmask-cert-dir')),
    'Для external нужны --selfmask и --selfmask-cert-dir.');
  check(get('selfmask-cert-dir') && get('selfmask-cert') !== 'external', 'Для --selfmask-cert-dir нужен --selfmask-cert external.');
  check(get('selfmask-cert') && !get('selfmask') && !hasWeb, 'Укажите --selfmask или включите WEB.');
  check(!!get('tgbot-token') !== !!get('tgbot-admin'), 'Укажите токен и администратора Telegram-бота вместе.');
  check(get('engine-sha256') && !get('engine-url'), '--engine-sha256 требует --engine-url.');
  check(get('web-decoy') === 'upstream' && !get('web-decoy-upstream'), 'Укажите --web-decoy-upstream.');
  const args: string[] = [];
  const labels = new Set<string>();
  for (const {name} of options) {
    for (const value of values[name] || []) {
      if (!value) continue;
      const flag = aliases[name] || name;
      if (name === '--force') { args.push(flag); continue; }
      check(/[\x00-\x1f\x7f]/.test(value) || value.startsWith('--'), 'Проверьте значение ' + flag);
      if (name.endsWith('-port') || name === '--port') {
        check(!/^\d+$/.test(value) || +value < 1 || +value > 65535, flag + ' должен быть от 1 до 65535.');
      }
      if (name === '--secret' || name === '--user') {
        const [label, key, extra] = name === '--user' ? value.split('|') : value.includes(':') ? value.split(':') : ['default', value];
        check(name === '--secret' && extra !== undefined, 'Формат --secret — метка:ключ или ключ.');
        check(!label || !key || !/^[a-f0-9]{32}$/i.test(key) || labels.has(label), 'Проверьте ключ и уникальность метки в ' + flag);
        labels.add(label);
      }
      check(name === '--mtdd-tune' && !/^[^=]+=/.test(value), '--mtdd-tune задаётся в формате ключ=значение.');
      args.push(flag + ' ' + quote(value));
    }
  }
  const loader = ['--branch', branch];
  if (version) loader.push('--version', version);
  if (get('forced')) loader.push('--forced');
  if (!args.length) args.push('--mode manager');
  return [
    '(', '  set -e', '  file=$(mktemp)', '  trap \'rm -f -- "$file"\' EXIT',
    '  curl -fsSL https://raw.githubusercontent.com/Liafanx/MTProxyL/' + branch + '/install.sh -o "$file"',
    '  bash "$file" ' + loader.join(' ') + ' --', ...args.map(arg => '    ' + arg),
  ].map((line,i) => i >= 5 && i < args.length + 5 ? line + ' \\' : line).concat(')').join('\n');
}
