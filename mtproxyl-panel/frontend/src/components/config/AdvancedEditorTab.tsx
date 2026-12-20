import { useEffect, useRef, useState } from 'react';
import Editor from '@monaco-editor/react';
import { useTheme } from '@/hooks/useTheme';

interface AdvancedEditorTabProps {
  content: string;
  readOnly?: boolean;
  onSave?: () => void;
  onChange: (content: string) => void;
}

/**
 * Monaco на телефоне не прокручивается пальцем: он перехватывает touch-события
 * ради собственного выделения, а вложенный скролл-контейнер вокруг него
 * довершает дело. Ниже этой ширины показываем обычную textarea — она
 * прокручивается нативно, нормально дружит с экранной клавиатурой и умеет
 * выделять текст так, как ожидает мобильный браузер.
 */
const MOBILE_BREAKPOINT_PX = 768;

function useIsNarrow(): boolean {
  const [narrow, setNarrow] = useState(
    () => typeof window !== 'undefined' && window.innerWidth < MOBILE_BREAKPOINT_PX,
  );

  useEffect(() => {
    const mq = window.matchMedia(`(max-width: ${MOBILE_BREAKPOINT_PX - 1}px)`);
    const onChange = (e: MediaQueryListEvent) => setNarrow(e.matches);
    setNarrow(mq.matches);
    mq.addEventListener('change', onChange);
    return () => mq.removeEventListener('change', onChange);
  }, []);

  return narrow;
}

export function AdvancedEditorTab({ content, onChange, readOnly, onSave }: AdvancedEditorTabProps) {
  const [plain, setPlain] = useState(false);
  const saveRef = useRef(onSave);
  saveRef.current = onSave;
  const { scheme } = useTheme();
  const narrow = useIsNarrow();

  useEffect(() => {
    const handleKeyDown = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key === 's') {
        e.preventDefault();
        saveRef.current?.();
      }
    };

    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, []);

  if (narrow || plain) {
    return (
      <div className="flex min-h-[55dvh] flex-col">
        <textarea
          aria-label="Конфигурация Telemt в формате TOML"
          value={content}
          readOnly={readOnly}
          onChange={(e) => onChange(e.target.value)}
          spellCheck={false}
          autoCapitalize="off"
          autoCorrect="off"
          className="min-h-[55dvh] w-full resize-y bg-surface p-3 font-mono text-sm leading-relaxed text-text"
        />
      </div>
    );
  }

  return (
    <div className="h-[60dvh]">
      <Editor
        height="100%"
        defaultLanguage="toml"
        value={content}
        onChange={(value) => onChange(value || '')}
        loading={<button className="p-3 text-accent" onClick={() => setPlain(true)}>Открыть без подсветки</button>}
        theme={scheme === 'dark' ? 'vs-dark' : 'light'}
        options={{
          readOnly,
          ariaLabel: 'Конфигурация Telemt в формате TOML',
          minimap: { enabled: false },
          fontSize: 14,
          lineNumbers: 'on',
          scrollBeyondLastLine: false,
          automaticLayout: true,
          tabSize: 2,
          wordWrap: 'on',
        }}
      />
    </div>
  );
}
