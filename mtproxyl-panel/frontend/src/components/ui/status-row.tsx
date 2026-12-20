type StatusRowProps = {
  label: string;
  value: string;
  mono?: boolean;
};

export function StatusRow({ label, value, mono }: StatusRowProps) {
  return (
    <div className="flex items-start justify-between gap-4 [overflow-wrap:anywhere]">
      <span className="min-w-0 max-w-[48%] shrink-0 text-text-secondary">{label}</span>
      <span className={`min-w-0 text-right text-text-primary${mono ? ' font-mono text-xs' : ''}`}>
        {value}
      </span>
    </div>
  );
}
