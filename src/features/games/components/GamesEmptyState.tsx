import { SPORT_LABELS, type GamesSport } from '../types';

// Rough season windows — copy only, no data effect.
const OFF_SEASON_COPY: Record<GamesSport, string> = {
  nfl: 'The NFL season kicks off in September. Check back then!',
  cfb: 'College Football returns in late August. Check back then!',
  nba: 'The NBA season tips off in October. Check back then!',
  ncaab: 'College Basketball tips off in November. Check back then!',
  mlb: 'No MLB games on the slate right now.',
};

export function GamesEmptyState({ sport, hasSearch, onClearSearch }: { sport: GamesSport; hasSearch: boolean; onClearSearch: () => void }) {
  return (
    <div className="wps-empty">
      <strong>{hasSearch ? 'No matching games' : `No ${SPORT_LABELS[sport]} games`}</strong>
      <p>{hasSearch ? `No ${SPORT_LABELS[sport]} games match your search.` : OFF_SEASON_COPY[sport]}</p>
      {hasSearch && <button type="button" className="wps-btn" onClick={onClearSearch}>Clear search</button>}
    </div>
  );
}

export function GamesErrorState({ message, onRetry }: { message: string; onRetry: () => void }) {
  return (
    <div className="wps-empty" role="alert">
      <strong>Couldn&apos;t load games</strong>
      <p className="wps-small" style={{ maxWidth: 280, overflowWrap: 'anywhere' }}>{message}</p>
      <button type="button" className="wps-btn" onClick={onRetry}>Try again</button>
    </div>
  );
}
