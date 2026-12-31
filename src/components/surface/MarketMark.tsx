const MARKS = {
  spread: ['±', 'var(--wps-blue)', 'Spread'],
  moneyline: ['ML', 'var(--wps-purple)', 'Moneyline'],
  over: ['↑', 'var(--wps-green)', 'Over'],
  under: ['↓', 'var(--wps-amber)', 'Under'],
  other: ['•', 'var(--wps-dim)', 'Other market'],
} as const;

export type MarketKind = keyof typeof MARKS;

export function marketKind(market: string, side?: string): MarketKind {
  if (side === 'over' || side === 'under') return side;
  if (/spread/.test(market)) return 'spread';
  return /h2h|moneyline/.test(market) ? 'moneyline' : 'other';
}

/** The small colored market badge in front of a pick's title. */
export function MarketMark({ kind }: { kind: MarketKind }) {
  const [glyph, color, label] = MARKS[kind];
  return <span className="wps-mark" style={{ '--mark': color } as React.CSSProperties} title={label} aria-hidden>{glyph}</span>;
}
