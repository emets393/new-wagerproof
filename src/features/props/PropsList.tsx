import { useState, type ReactNode } from 'react';
import { RefreshCw, Trophy, Zap } from 'lucide-react';
import { FeedControls, MenuPill } from '@/components/surface/FeedControls';
import { SurfaceHeader } from '@/components/surface/SurfaceHeader';
import { cn } from '@/lib/utils';
import type { PropsSport } from './usePropsUrlState';

const SPORTS = [{ value: 'nfl', label: 'NFL' }, { value: 'nba', label: 'NBA' }, { value: 'mlb', label: 'MLB' }];

/** The header, search and pills every sport's props list shares. */
export function PropsListFrame({ sport, onSport, query, onQuery, placeholder, onSort, sorted, onRefresh, loading, error, tools, pills, children }: {
  sport: PropsSport; onSport: (sport: PropsSport) => void; query: string; onQuery: (query: string) => void; placeholder: string;
  onSort?: () => void; sorted?: boolean; onRefresh: () => void; loading: boolean; error?: string | null;
  /** The sport's own research tools, such as the NFL cheat sheet. */
  tools?: ReactNode; pills?: ReactNode; children: ReactNode;
}) {
  return (
    <div className="wps">
      <div className="wps-scroll wps-list h-full">
        <SurfaceHeader title="Props">
          <button type="button" aria-label="Refresh props" disabled={loading} onClick={onRefresh}><RefreshCw size={18} className={cn(loading && 'animate-spin')} /></button>
        </SurfaceHeader>
        <FeedControls query={query} onQuery={onQuery} placeholder={placeholder} onSort={onSort} sorted={sorted}>
          <MenuPill label={sport.toUpperCase()} options={SPORTS} value={sport} onChange={(value) => onSport(value as PropsSport)} />
          {pills}
        </FeedControls>
        {tools && <div className="wps-tools">{tools}</div>}
        {error && <div className="wps-note" role="status"><span>Props couldn&apos;t load. {error}</span><button type="button" className="wps-link" onClick={onRefresh}>Try again</button></div>}
        {loading ? <div aria-hidden>{[0, 1, 2, 3, 4].map((row) => <div key={row} className="wps-skeleton" />)}</div> : children}
      </div>
    </div>
  );
}

export function PropsEmpty({ title, body }: { title: string; body: string }) {
  return <div className="wps-empty"><strong>{title}</strong><p>{body}</p></div>;
}

/** One player and market, as Search and the native Props tab lay it out. */
export function PropRow({ id, name, photo, fallback, bet, meta, price, book, form, badge, spotlight, reason, faded, selected, onOpen }: {
  id: string; name: string; photo: string | null | undefined; fallback: string; bet: string; meta: string;
  price?: string | null; book?: ReactNode; form?: ReactNode; badge?: string | null; spotlight?: boolean; reason?: string | null;
  faded?: boolean; selected: boolean; onOpen: () => void;
}) {
  const [noPhoto, setNoPhoto] = useState(false);
  return (
    <li className={cn('wps-found', selected && 'is-active', faded && 'is-faded')}>
      <button type="button" className="wps-found-main" data-pick={id} aria-current={selected || undefined} onClick={onOpen}>
        <span className="wps-headshot">{photo && !noPhoto ? <img src={photo} alt="" loading="lazy" onError={() => setNoPhoto(true)} /> : fallback}</span>
        <span style={{ minWidth: 0, flex: 1 }}>
          <strong>{name}</strong>
          <span className="wps-prop-bet">{bet}</span>
          <span className="wps-meta">{meta}</span>
          {(badge || spotlight) && (
            <span className={cn('wps-prop-badge', spotlight && 'is-spotlight')}>{spotlight ? <Trophy size={12} aria-hidden /> : <Zap size={12} aria-hidden />}{spotlight ? 'Spotlight' : badge}</span>
          )}
          {reason && <span className="wps-prop-why">{reason}</span>}
        </span>
        <span className="wps-prop-side">
          {(price || book) && <span>{book}{price && <b className="wps-num">{price}</b>}</span>}
          {form}
        </span>
      </button>
    </li>
  );
}
