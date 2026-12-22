import { options, sensitive, type Draft } from './installExpert';
import presets from './installTemplates.json';

export type Template = { name:string; values:Draft };
export const builtin:Template[] = presets.map(({name,fields}) => ({
  name, values:Object.fromEntries(Object.entries(fields).map(([k,v]) => [k,[v]])),
}));

// Пользовательские строки подключения, адреса с авторизацией и произвольные URL не переносим.
const skip = new Set(['--force','--forced','--engine-url','--engine-sha256','--tgbot-admin',
  '--selfmask-email','--web-decoy-upstream','--block','--block-file','--shaping-exempt-profile']);
const allowed = new Set([...options.map(o => o.name),'--branch','--version']);
function safeValue(key:string, value:string) {
  if (!allowed.has(key) || sensitive(key) || skip.has(key)) return false;
  if (key === '--branch') return ['dev','main'].includes(value);
  if (key === '--mtdd-tune') return /^[a-zA-Z0-9._]+=(true|false|-?\d+(\.\d+)?)$/.test(value) &&
    !/secret|token|key|password/i.test(value);
  if (key === '--selfmask-template') return ['stub','filemanager','catrunner','mekorunner','mekodoom'].includes(value);
  return value.length <= 2048 && !/[\x00-\x1f\x7f]|:\/\/|[?#]/.test(value);
}
export function templateFields(draft:Draft) {
  const values:Draft = {};
  const omitted:string[] = [];
  for (const [k,rows] of Object.entries(draft)) {
    if (!Array.isArray(rows) || rows.some(v => typeof v !== 'string')) throw new Error('Некорректный шаблон');
    const filled = rows.filter(Boolean);
    const safe = filled.filter(v => safeValue(k,v));
    if (safe.length < filled.length) omitted.push(k);
    if (safe.length) values[k] = safe;
  }
  return {values,omitted};
}

export function readTemplates(key:string):Template[] {
  const data = JSON.parse(localStorage.getItem(key) || '[]');
  if (!Array.isArray(data)) throw new Error('Не удалось прочитать шаблоны');
  return data.map(({name,values}) => {
    if (typeof name !== 'string' || !values || typeof values !== 'object') throw new Error('Повреждён шаблон');
    return {name, values:templateFields(values).values};
  });
}
