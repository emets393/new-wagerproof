import type { CSSProperties, ReactNode } from 'react';
import type { LaunchBook } from '@/features/betslip/types';

/** Native WatchlistBookTheme colors. The bar stays dark in light mode, as it does on iOS. */
const THEMES: Record<LaunchBook, [tint: string, base: string, ink: string, accent: string]> = {
  draftkings: ['#153a2a', '#0d1e18', '#6de79e', '#ff872e'],
  fanduel: ['#12376c', '#0c1c34', '#75bdff', '#118fff'],
  williamhill_us: ['#22403c', '#102321', '#efcf83', '#e6b454'],
  fanatics: ['#522027', '#270f18', '#ff9398', '#ff3f50'],
};

export function BookBar({ book, children }: { book: LaunchBook; children: ReactNode }) {
  const [tint, base, ink, accent] = THEMES[book];
  const style = { '--book-tint': tint, '--book-base': base, '--book-ink': ink, '--book-accent': accent } as CSSProperties;
  return <div className="wps-book" style={style}>{children}</div>;
}

export function BookLogo({ book, size = 30 }: { book: LaunchBook; size?: number }) {
  return (
    <img
      src={`/sportsbooks/${book}.png`}
      alt=""
      style={{ width: size, height: size, ...(book === 'fanatics' ? { background: '#e42438' } : {}) }}
    />
  );
}
