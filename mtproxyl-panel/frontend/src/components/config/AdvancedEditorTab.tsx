import { useEffect, useRef } from 'react';
import { CodeEditor } from '@/components/ui/CodeEditor';

interface AdvancedEditorTabProps {
  content: string;
  readOnly?: boolean;
  onSave?: () => void;
  onChange: (content: string) => void;
}

export function AdvancedEditorTab({ content, onChange, readOnly, onSave }: AdvancedEditorTabProps) {
  const saveRef = useRef(onSave);
  saveRef.current = onSave;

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

  return (
    <div className="h-[60dvh]">
      <CodeEditor
        height="100%"
        value={content}
        onChange={onChange}
        onSave={onSave}
        readOnly={readOnly}
        ariaLabel="Конфигурация Telemt в формате TOML"
      />
    </div>
  );
}
