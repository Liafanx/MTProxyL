import rows from './parameterIndex.json';
import catalog from './installCatalog.json';

export interface Match { key:string; path:string; title:string; description:string }
type Entry = Match & { engine:string; text:string };
const normalize = (s:string) => s.toLowerCase().replace(/ё/g,'е').replace(/[-_.:/\s]+/g,' ').trim();
const index:Entry[] = [];
function add(path:string, key:string, title:string, description:string, engine='', aliases='') {
  index.push({path, key, title, description, engine, text:normalize([key,title,description,engine,aliases].join(' '))});
}
const telemtOnly = new Set(['UNKNOWN_SNI_ACTION','PROXY_LOG_LEVEL','FAKE_CERT_LEN','PROXY_CONCURRENCY','PROXY_SECRET_URL','PROXY_CONFIG_V4_URL','PROXY_CONFIG_V6_URL','WEB_HOSTS']);
for (const [source,section,key,description] of rows) {
  if (source === 'telemt' || source === 'mtdd') {
    add('/expert',section+'.'+key,key,description,source);
    continue;
  }
  let path = '/' + source;
  if (source === 'settings') {
    path = key.startsWith('AVAILABILITY_') ? '/availability'
      : /^(BACKUP_|IP_HISTORY_|DC_RESTART_)/.test(key) ? '/maintenance' : '/proxy-settings';
  }
  const engine = key.startsWith('WEB_MTDD_') ? 'mtdd' : telemtOnly.has(key) ? 'telemt' : '';
  add(path,key,key,description,engine,key === 'AVAILABILITY_SOCKS' ? 'globalping socks5' : '');
}
add('/users','max_unique_ips','Лимит IP пользователя','Количество уникальных IP-адресов','', 'max_ips');
add('/users','max_tcp_conns','Лимит TCP пользователя','Одновременные соединения','', 'max_conns');
add('/users','data_quota_bytes','Квота трафика пользователя','Лимит трафика в байтах');
add('/users','expiration_rfc3339','Срок действия пользователя','Дата окончания доступа');
add('/builder','templates','Шаблоны конфигураций','Сохранить или загрузить параметры установки','','пресеты');
add('/certs','certs','Обслуживание сертификатов',"Сроки действия, продление Let's Encrypt, deploy-hook и применение",'','certbot ssl tls renew auto-renew сертификат');
add('/notifications','notifications','Центр уведомлений','Актуальные предупреждения по прокси, сертификатам, доступности, срокам доступа и обновлениям','','алерты alerts колокольчик события');
add('/builder','--branch','--branch','Ветка MTProxyL для установки');
add('/builder','--version','--version','Версия MTProxyL');
add('/builder','--forced','--forced','Восстановить код загрузчиком');
for (const o of catalog.options) add('/builder',o.name,o.name,o.description || o.hint,'',[o.group,o.hint,...o.aliases].join(' '));

export function findParameters(query:string, paths:Set<string>, engine:string) {
  const q = normalize(query);
  if (!q) return [];
  const words = q.split(' ');
  const rank = (e:Entry) => {
    const title = normalize(e.title);
    if (e.key.toLowerCase() === query.toLowerCase() || title === q) return 0;
    if (title.startsWith(q)) return 1;
    return title.includes(q) ? 2 : 3;
  };
  return index.filter(e => paths.has(e.path) && (!e.engine || e.engine === engine)
    && (e.key !== 'BACKUP_RETENTION_DAYS' || paths.has('/backups'))
    && words.every(w => e.text.includes(w))).sort((a,b) => rank(a)-rank(b));
}
