import { useEffect, useId, useState, type ReactNode } from 'react';
import { Check, CheckCircle2, Circle } from 'lucide-react';
import { cn } from '@/lib/utils';

/** A titled group of rows. Settings shows it as an inset list, Create as flat rows (`.wps-setup`). */
export function Group({ title, footer, children }: { title?: ReactNode; footer?: ReactNode; children: ReactNode }) {
  return (
    <section className="wps-group">
      {title && <h2 className="wps-inset-head">{title}</h2>}
      <div className="wps-inset">{children}</div>
      {footer && <div className="wps-foot">{footer}</div>}
    </section>
  );
}

export function ScaleRow({ label, detail, value, labels, onChange }: { label: string; detail?: string; value: number; labels: readonly string[]; onChange: (value: number) => void }) {
  const id = useId();
  const step = Math.max(1, Math.min(5, value));
  return (
    <div>
      <div className="wps-line" style={{ alignItems: 'flex-start' }}>
        <div><label htmlFor={id} className="wps-field">{label}</label>{detail && <p className="wps-hint">{detail}</p>}</div>
        <span className="wps-value">{labels[step - 1]}</span>
      </div>
      <input
        id={id}
        type="range"
        className="wps-slider"
        min={1}
        max={5}
        step={1}
        value={step}
        aria-valuetext={labels[step - 1]}
        style={{ '--fill': `${(step - 1) * 25}%` } as React.CSSProperties}
        onChange={(event) => onChange(Number(event.target.value))}
      />
      <div className="wps-steps" aria-hidden>
        {labels.map((name, index) => <button key={name} type="button" tabIndex={-1} className={cn(index + 1 === step && 'is-on')} onClick={() => onChange(index + 1)}>{name}</button>)}
      </div>
    </div>
  );
}

export function ToggleRow({ label, detail, checked, disabled, onChange }: { label: ReactNode; detail?: string; checked: boolean; disabled?: boolean; onChange: (value: boolean) => void }) {
  const id = useId();
  return (
    <div className="wps-line">
      <div><span id={id} className="wps-field">{label}</span>{detail && <p className="wps-hint">{detail}</p>}</div>
      <button type="button" role="switch" aria-checked={checked} aria-labelledby={id} disabled={disabled} className="wps-switch" onClick={() => onChange(!checked)} />
    </div>
  );
}

export function SegmentRow({ label, value, options, onChange }: { label: string; value: string; options: ReadonlyArray<readonly [string, string]>; onChange: (value: string) => void }) {
  return (
    <div>
      <p className="wps-field" style={{ marginBottom: 10 }}>{label}</p>
      <div className="wps-segment" role="group" aria-label={label}>
        {options.map(([key, name]) => <button key={key} type="button" aria-pressed={value === key} onClick={() => onChange(key)}>{name}</button>)}
      </div>
    </div>
  );
}

/** One choice in a list. Settings marks it with a green check, Create with a filled circle. */
export function ChoiceRow({ icon, title, detail, selected, single, disabled, onClick }: { icon?: ReactNode; title: string; detail?: string; selected: boolean; single?: boolean; disabled?: boolean; onClick: () => void }) {
  return (
    <button type="button" role={single ? 'radio' : 'checkbox'} aria-checked={selected} disabled={disabled} className={cn('wps-choice', selected && 'is-on', !icon && 'is-plain')} onClick={onClick}>
      {icon && <span className="wps-choice-icon" aria-hidden>{icon}</span>}
      <span style={{ flex: 1, minWidth: 0 }}><strong>{title}</strong>{detail && <small>{detail}</small>}</span>
      <Check className="wps-choice-check" size={18} strokeWidth={3} aria-hidden />
      <span className="wps-choice-dot" aria-hidden>{selected ? <CheckCircle2 size={23} fill="currentColor" stroke="var(--wps-page)" /> : <Circle size={23} />}</span>
    </button>
  );
}

const LIMITS = { favorite: { min: -500, max: -100, start: -200 }, underdog: { min: 100, max: 500, start: 150 } };

export function OddsRow({ label, type, value, onChange }: { label: string; type: keyof typeof LIMITS; value: number | null; onChange: (value: number | null) => void }) {
  const id = useId();
  const limits = LIMITS[type];
  const format = (odds: number | null) => (odds === null ? '' : odds > 0 ? `+${odds}` : String(odds));
  const [text, setText] = useState(format(value));
  useEffect(() => setText((current) => (Number(current) === value ? current : format(value))), [value]);
  const parsed = Number(text.replace('−', '-'));
  const valid = value === null || (text.trim() !== '' && parsed >= limits.min && parsed <= limits.max);
  return (
    <div>
      <div className="wps-line" style={{ alignItems: 'flex-start' }}>
        <div>
          <label htmlFor={id} className="wps-field">{label}</label>
          <p className="wps-hint">{type === 'favorite' ? 'Skip heavier favorites once the price gets too steep.' : 'Only allow plus-money dogs that clear your floor.'}</p>
        </div>
        <span className="wps-value wps-dim">{value === null ? 'No limit' : format(value)}</span>
      </div>
      <div style={{ display: 'flex', gap: 12, marginTop: 12 }}>
        <input
          id={id}
          className="wps-input"
          inputMode="numeric"
          style={{ flex: 1, minWidth: 0, textAlign: 'center' }}
          placeholder={format(limits.start)}
          disabled={value === null}
          aria-invalid={!valid}
          value={text}
          onChange={(event) => {
            setText(event.target.value);
            const next = Number(event.target.value.replace('−', '-'));
            // Half-typed odds stay local, so only a price the engine accepts is saved.
            if (event.target.value.trim() && next >= limits.min && next <= limits.max) onChange(next);
          }}
          onBlur={() => setText(format(value))}
        />
        <button type="button" className={cn('wps-btn', value === null && 'is-prominent')} aria-pressed={value === null} onClick={() => onChange(value === null ? limits.start : null)}>No limit</button>
      </div>
      {!valid && <p className="wps-hint wps-red" role="alert">Use a price from {format(limits.min)} to {format(limits.max)}.</p>}
    </div>
  );
}

export function NameField({ value, taken, onChange }: { value: string; taken: boolean; onChange: (value: string) => void }) {
  const id = useId();
  return (
    <div>
      <div className="wps-line"><label htmlFor={id} className="wps-label" style={{ margin: 0 }}>Agent name</label><span className="wps-num wps-dim wps-small">{value.length}/50</span></div>
      <input id={id} className="wps-input" style={{ width: '100%', marginTop: 8 }} value={value} maxLength={50} placeholder="e.g. Sharp Signal" autoComplete="off" onChange={(event) => onChange(event.target.value)} />
      {taken && <p className="wps-hint" role="status">You already have an agent with this name.</p>}
    </div>
  );
}
