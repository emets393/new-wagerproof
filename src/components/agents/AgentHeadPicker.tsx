import { useRef } from 'react';
import { cn } from '@/lib/utils';
import { getPrimaryColor } from '@/utils/agentColors';
import { AgentHead } from './AgentHead';

const SHAPES = ['Circle', 'Drop', 'Cloud', 'Square', 'Flower', 'Capsule', 'Plus', 'Arch'];
const PALETTE = [
  ['#ef4444', 'Red'], ['#f97316', 'Orange'], ['#f59e0b', 'Amber'], ['#22c55e', 'Green'], ['#14b8a6', 'Teal'],
  ['#06b6d4', 'Cyan'], ['#3b82f6', 'Blue'], ['#6366f1', 'Indigo'], ['#8b5cf6', 'Violet'], ['#ec4899', 'Pink'],
];

/** Shape and color, as the native picker lays them out. Shape is avatar_profiles.sprite_index (0–7). */
export function AgentHeadPicker({ value, color, onChange, onColorChange }: {
  value: number;
  color: string;
  onChange: (spriteIndex: number) => void;
  onColorChange: (color: string) => void;
}) {
  // A legacy gradient keeps its stored value unless the owner picks another color, and can be restored.
  const original = useRef(color).current;
  const selected = getPrimaryColor(color).toLowerCase();
  const originalHex = getPrimaryColor(original).toLowerCase();
  const swatches = PALETTE.some(([hex]) => hex === originalHex) ? PALETTE : [...PALETTE, [originalHex, 'Custom color']];
  return (
    <div>
      <p className="wps-label">Shape</p>
      <div role="radiogroup" aria-label="Agent shape" className="wps-shapes">
        {SHAPES.map((name, index) => (
          <button key={name} type="button" role="radio" aria-checked={value === index} aria-label={name} onClick={() => onChange(index)} className={cn(value === index && 'is-on')}>
            <AgentHead agentId={`head-${index}`} spriteIndex={index} color={value === index ? color : '#8F939C'} size={36} animated={false} />
          </button>
        ))}
      </div>
      <p className="wps-label" style={{ marginTop: 18 }}>Color</p>
      <div role="radiogroup" aria-label="Agent color" className="wps-swatches">
        {swatches.map(([hex, label]) => (
          <button key={hex} type="button" role="radio" aria-checked={selected === hex} aria-label={label} className={cn(selected === hex && 'is-on')} onClick={() => { if (selected !== hex) onColorChange(hex === originalHex ? original : hex); }}>
            <i style={{ background: hex }} />
          </button>
        ))}
      </div>
    </div>
  );
}
