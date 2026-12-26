import { useUnsavedChanges } from '@/hooks/useUnsavedChanges';
import { useParameterTarget } from '@/hooks/useParameterTarget';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Lock, RotateCcw, Search, Zap } from 'lucide-react';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { ErrorAlert } from '@/components/ErrorAlert';
import { CollapsibleSection } from '@/components/CollapsibleSection';
import { ParamField } from '@/components/ParamField';
import { ManagerOnlyNotice } from '@/components/ManagerOnlyNotice';
import { useManagerOnly, useMtproxyl } from '@/hooks/useMtproxyl';
import { mtproxylExpertApi, type ExpertParam, type SuperExpertStatus } from '@/lib/api';

/**
 * Значение поля без правки: override, иначе умолчание. Умолчание словами
 * («без лимита», «авто» у mtdd) в числовое поле не кладём — поле пустое.
 */
function baseValue(p: ExpertParam): string {
  if (p.managed) return p.current ?? '';
  if (p.has_override) return p.override;
  if (p.type === 'json') { try { JSON.parse(p.default); } catch { return ''; } }
  if (p.validator.startsWith('range:') && !/^\d+$/.test(p.default)) return '';
  return p.default;
}

/** Совпадает ли параметр со строкой поиска. */
function matches(p: ExpertParam, q: string): boolean {
  if (!q) return true;
  const needle = q.toLowerCase();
  return (
    (p.section + '.' + p.key).toLowerCase().includes(needle) ||
    p.section.toLowerCase().includes(needle) ||
    p.description.toLowerCase().includes(needle)
  );
}

export function ExpertPage({ sectionPrefix = '' }: { sectionPrefix?: string } = {}) {
  const [params, setParams] = useState<ExpertParam[]>([]);
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const { target, mark, navigationKey } = useParameterTarget();
  const [search, setSearch] = useState(sectionPrefix ? '' : target);
  const [onlyOverridden, setOnlyOverridden] = useState(false);
  useEffect(() => {
    if (!sectionPrefix) { setSearch(target); setOnlyOverridden(false); }
  }, [navigationKey, sectionPrefix, target]);
  // Пока конфигом владеет пользователь, MTProxyL отклоняет expert set/clear:
  // его правки всё равно были бы затёрты файлом супер эксперта.
  const [superExpert, setSuperExpert] = useState<SuperExpertStatus | null>(null);

  const { allowed: managerAllowed, loading: modeLoading } = useManagerOnly();
  const { engineKind } = useMtproxyl();
  const isMtdd = engineKind === 'mtdd';
  const allowed = managerAllowed || isMtdd;

  const load = useCallback(async () => {
    // Экспертные параметры правят собственный конфиг движка, которого в
    // реаниматоре нет — MTProxyL такую команду отклонит.
    if (!allowed) {
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      const [catalog, se] = await Promise.all([
        mtproxylExpertApi.catalog(),
        // Статус читаем отдельно: сам каталог доступен и в режиме супер
        // эксперта, а вот запись — нет.
        mtproxylExpertApi.superExpert().catch(() => null),
      ]);
      setParams(sectionPrefix ? catalog.filter((p) => p.section === sectionPrefix) : catalog);
      setSuperExpert(se);
      setEdits({});
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось загрузить каталог');
    } finally {
      setLoading(false);
    }
  }, [allowed, sectionPrefix]);

  useEffect(() => {
    void load();
  }, [load]);

  const idOf = (p: ExpertParam) => `${p.section}.${p.key}`;

  // Эффективное значение: правка → override → значение по умолчанию.
  const valueOf = (p: ExpertParam) => edits[idOf(p)] ?? baseValue(p);

  const dirty = useMemo(
    () =>
      params.filter((p) => {
        const e = edits[idOf(p)];
        if (e === undefined) return false;
        return e !== baseValue(p);
      }),
    [edits, params],
  );
  useUnsavedChanges(dirty.length > 0);

  const visible = useMemo(
    () => params.filter((p) => matches(p, search) && (!onlyOverridden || p.has_override)),
    [params, search, onlyOverridden],
  );

  const sections = useMemo(() => {
    const out = new Map<string, ExpertParam[]>();
    for (const p of visible) {
      out.set(p.section, [...(out.get(p.section) ?? []), p]);
    }
    return [...out.entries()].sort(([a], [b]) => a.localeCompare(b));
  }, [visible]);

  const overriddenCount = params.filter((p) => p.has_override).length;
  const readOnly = superExpert?.active ?? false;

  const save = async () => {
    if (dirty.length === 0) return;
    setSaving(true);
    setNotice(null);
    try {
      // Последовательно: каждая запись переписывает файл override целиком.
      for (const p of dirty) {
        await mtproxylExpertApi.set(p.section, p.key, edits[idOf(p)]);
      }
      // Конфиг пересобирается один раз на всю пачку, а не после каждой правки.
      await mtproxylExpertApi.apply();
      const needsRestart = dirty.some((p) => !p.hot_reload);
      setNotice(
        `Сохранено параметров: ${dirty.length}, конфиг пересобран.` +
          (isMtdd
            ? needsRestart
              ? ' mtdd перезапущен: часть значений применяется только так.'
              : ' Применено без обрыва клиентов.'
            : needsRestart
              ? ' Часть значений вступит в силу только после перезапуска прокси.'
              : ' Все значения применены на лету.'),
      );
      setError(null);
      await load();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось сохранить параметры');
    } finally {
      setSaving(false);
    }
  };

  const clearOne = async (p: ExpertParam) => {
    try {
      await mtproxylExpertApi.clear(p.section, p.key);
      await mtproxylExpertApi.apply();
      setNotice(`Значение [${p.section}] ${p.key} возвращено к сгенерированному`);
      setError(null);
      await load();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Не удалось сбросить параметр');
    }
  };

  return (
    <div className="p-4 lg:p-6 space-y-4">
      <div>
        {sectionPrefix
          ? <h2 className="text-lg font-semibold text-text">Параметры WEB mtdd</h2>
          : <h1 className="text-xl font-semibold text-text">Экспертные параметры</h1>}
        <p className="text-sm text-text-secondary mt-1">
          {isMtdd
            ? 'Ключи JSON-конфига mtdd: умолчания и допустимые значения — как у самого mtdd. ' +
              'В Manager значения хранятся отдельно (tune.json), у цели — в её конфиге. ' +
              '«На лету» — без обрыва клиентов, остальное применяется перезапуском mtdd. ' +
              'Порт, домен, маскировку и рекламный тег задают «Настройки прокси».'
            : 'Точечная правка конфигурации движка telemt. Значения накладываются поверх ' +
              'сгенерированного конфига, поэтому переустановка и смена настроек их не затирают.'}
        </p>
      </div>

      {!modeLoading && !allowed && <ManagerOnlyNotice feature="Экспертные параметры" />}

      {allowed && (
        <>
          {readOnly && (
            <div className="bg-warning/10 border border-warning/30 rounded-lg p-4 flex items-start gap-3">
              <Lock size={18} className="text-warning shrink-0 mt-0.5" />
              <div className="text-sm text-text-secondary space-y-1">
                <p className="text-text-primary">Правка недоступна: включён режим супер эксперта.</p>
                <p>
                  Конфигурацией движка сейчас управляете вы через свой файл, и MTProxyL
                  отклоняет точечные правки — они всё равно были бы затёрты. Значения ниже
                  показаны только для справки.
                </p>
              </div>
            </div>
          )}

          {error && <ErrorAlert message={error} onRetry={load} />}
          {notice && (
            <div className="bg-accent/10 border border-accent/30 rounded-lg p-3 text-sm text-text-primary">
              {notice}
            </div>
          )}

          <Card>
            <CardContent className="pt-4 flex flex-wrap items-center gap-3">
              <div className="relative flex-1 min-w-[220px]">
                <Search
                  size={16}
                  className="absolute left-3 top-1/2 -translate-y-1/2 text-text-secondary"
                />
                <Input
                  value={search}
                  onChange={(e) => setSearch(e.target.value)}
                  placeholder="Поиск по ключу, секции или описанию…"
                  className="pl-9"
                />
              </div>
              <label className="flex items-center gap-2 text-sm text-text-secondary cursor-pointer">
                <input
                  type="checkbox"
                  checked={onlyOverridden}
                  onChange={(e) => setOnlyOverridden(e.target.checked)}
                  className="accent-[var(--color-accent,#3b82f6)]"
                />
                Только изменённые ({overriddenCount})
              </label>
              <span className="text-xs text-text-secondary">
                Показано: {visible.length} из {params.length}
              </span>
            </CardContent>
          </Card>

          {loading && params.length === 0 ? (
            <div className="text-sm text-text-secondary">Загрузка…</div>
          ) : sections.length === 0 ? (
            <div className="text-sm text-text-secondary">Ничего не найдено</div>
          ) : (
            <div className="space-y-3">
              {sections.map(([section, list]) => (
                <CollapsibleSection
                  key={section + ':' + Boolean(search) + ':' + navigationKey}
                  title={section}
                  badge={String(list.length)}
                  defaultOpen={Boolean(sectionPrefix) || Boolean(search) || onlyOverridden}
                >
                  <div className="space-y-4">
                    {list.map((p) => (
                      <div key={idOf(p)} {...mark(idOf(p))} className="flex flex-col lg:flex-row lg:items-start gap-2 lg:gap-4">
                        <div className="lg:w-1/2 min-w-0">
                          <div className="flex items-center gap-2 flex-wrap">
                            <span className="text-sm font-mono text-text-primary">{p.key}</span>
                            {p.hot_reload && (
                              <span
                                title="Применяется без перезапуска"
                                className="inline-flex items-center gap-1 text-xs text-success bg-success/15 px-1.5 py-0.5 rounded"
                              >
                                <Zap size={10} />
                                на лету
                              </span>
                            )}
                            {p.has_override && (
                              <span className="text-xs text-accent bg-accent/15 px-1.5 py-0.5 rounded">
                                изменён
                              </span>
                            )}
                          </div>
                          <div className="text-xs text-text-secondary mt-0.5">{p.description}{p.managed && " · Задаётся настройками MTProxyL"}</div>
                          {p.hint && (
                            <div className="text-xs text-text-secondary/70 mt-0.5">{p.hint}</div>
                          )}
                          <div className="text-xs text-text-secondary/70 mt-0.5 font-mono">
                            по умолчанию: {p.default || '—'}
                          </div>
                        </div>
                        <div className="flex items-start gap-2">
                          <ParamField
                            param={p}
                            value={valueOf(p)}
                            disabled={readOnly || p.managed}
                            onChange={(v) => setEdits((prev) => ({ ...prev, [idOf(p)]: v }))}
                          />
                          {p.has_override && !readOnly && !p.managed && (
                            <Button
                              size="sm"
                              variant="outline"
                              title="Вернуть сгенерированное значение"
                              onClick={() => clearOne(p)}
                            >
                              <RotateCcw size={14} />
                            </Button>
                          )}
                        </div>
                      </div>
                    ))}
                  </div>
                </CollapsibleSection>
              ))}
            </div>
          )}

          {dirty.length > 0 && !readOnly && (
            <div className="sticky bottom-4 bg-surface border border-accent/40 rounded-lg p-3 flex items-center gap-3 flex-wrap shadow-lg">
              <span className="text-sm text-text-primary flex-1">
                Изменено параметров: {dirty.length}
              </span>
              <Button variant="outline" onClick={() => setEdits({})} disabled={saving}>
                Отменить
              </Button>
              <Button onClick={save} disabled={saving}>
                {saving ? 'Сохранение…' : 'Сохранить'}
              </Button>
            </div>
          )}
        </>
      )}
    </div>
  );
}
