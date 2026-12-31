import * as React from 'react';
import { RefreshCw } from 'lucide-react';
import { FreemiumUpgradeBanner } from '@/components/FreemiumUpgradeBanner';
import { StarButton } from '@/components/StarButton';
import { FeedControls, Pill } from '@/components/surface/FeedControls';
import { Sheet, SheetChoices } from '@/components/surface/Sheet';
import { SurfaceHeader } from '@/components/surface/SurfaceHeader';
import type { GameAgentConsensus } from '@/services/agentConsensusService';
import { cn } from '@/lib/utils';
import { groupGamesByDate, sortGames } from '../api/shared';
import { GAMES_SPORTS, SPORT_LABELS, type GameFeedItem, type GamesSortKey, type GamesSport } from '../types';
import { GamesEmptyState, GamesErrorState } from './GamesEmptyState';
import { MatchupRow } from './MatchupRow';

// Per-sport feed scroll positions survive sport switches and remounts.
const scrollPositions = new Map<GamesSport, number>();

/** Free accounts open this many games per sport, in the order shown. */
const FREE_GAMES = 2;

interface GamesFeedPanelProps {
  sport: GamesSport;
  onSportChange: (sport: GamesSport) => void;
  games: GameFeedItem[];
  isLoading: boolean;
  error: string | null;
  onRetry: () => void;
  onRefresh: () => void;
  selectedGameId: string | null;
  onSelectGame: (id: string) => void;
  isFreemiumUser: boolean;
  isAdmin: boolean;
  onLockedClick: () => void;
  /** Owned by GamesPage so the detail pane shares the same slate-wide fetch. */
  consensusByGameId: Map<string, GameAgentConsensus>;
}

/** The games column: native header, search, sport pills and date-grouped matchup rows. */
export function GamesFeedPanel({
  sport, onSportChange, games, isLoading, error, onRetry, onRefresh, selectedGameId, onSelectGame,
  isFreemiumUser, isAdmin, onLockedClick, consensusByGameId,
}: GamesFeedPanelProps) {
  const [searchText, setSearchText] = React.useState('');
  const [sortKey, setSortKey] = React.useState<GamesSortKey>('time');
  const [sorting, setSorting] = React.useState(false);
  const scrollRef = React.useRef<HTMLDivElement>(null);

  // Reset transient list state when the sport changes.
  React.useEffect(() => {
    setSearchText('');
    setSortKey('time');
  }, [sport]);

  // Restore per-sport scroll position once content is available.
  React.useLayoutEffect(() => {
    if (!isLoading && scrollRef.current) scrollRef.current.scrollTop = scrollPositions.get(sport) ?? 0;
  }, [sport, isLoading]);

  const sorted = React.useMemo(() => sortGames(games, sortKey, false, searchText), [games, sortKey, searchText]);
  const groups = React.useMemo(() => groupGamesByDate(sorted), [sorted]);
  const order = React.useMemo(() => new Map(groups.flatMap((group) => group.games).map((game, index) => [game.id, index])), [groups]);

  // Sorting by the model's edge is a Pro tool, so a free account sees it but lands on the plans.
  const proSorts = ['spread', 'ou'];
  const sorts = [
    { value: 'time', label: 'Time' },
    { value: 'ml', label: 'Win probability' },
    ...(sport === 'mlb' ? [] : [{ value: 'spread', label: 'Spread value' }]),
    { value: 'ou', label: 'O/U value' },
  ].map((option) => (isFreemiumUser && proSorts.includes(option.value) ? { ...option, label: `${option.label} · Pro` } : option));
  const chooseSort = (value: string) => (isFreemiumUser && proSorts.includes(value) ? onLockedClick() : setSortKey(value as GamesSortKey));

  return (
    <div className="wps">
      <div ref={scrollRef} className="wps-scroll wps-list h-full" onScroll={(event) => scrollPositions.set(sport, event.currentTarget.scrollTop)}>
        <SurfaceHeader title="Games">
          <button type="button" aria-label="Refresh games" disabled={isLoading} onClick={onRefresh}><RefreshCw size={18} className={cn(isLoading && 'animate-spin')} /></button>
        </SurfaceHeader>
        <FeedControls query={searchText} onQuery={setSearchText} placeholder="Search teams" onSort={() => setSorting(true)} sorted={sortKey !== 'time'}>
          {GAMES_SPORTS.map((item) => <Pill key={item} on={item === sport} onClick={() => onSportChange(item)}>{SPORT_LABELS[item]}</Pill>)}
        </FeedControls>

        {isLoading ? (
          <div aria-hidden>{[0, 1, 2, 3, 4].map((row) => <div key={row} className="wps-skeleton" style={{ height: 92 }} />)}</div>
        ) : error ? (
          <GamesErrorState message={error} onRetry={onRetry} />
        ) : sorted.length === 0 ? (
          <GamesEmptyState sport={sport} hasSearch={!!searchText.trim()} onClearSearch={() => setSearchText('')} />
        ) : groups.map((group) => (
          <section key={group.date || 'unknown'}>
            <div className="wps-section">
              <h2 className="wps-h2">{group.label}</h2>
              <span className="wps-dim">{group.games.length} game{group.games.length === 1 ? '' : 's'}</span>
            </div>
            <ul className="wps-rows">
              {group.games.map((item) => {
                const locked = isFreemiumUser && order.get(item.id)! >= FREE_GAMES;
                return (
                  <MatchupRow
                    key={item.id}
                    item={item}
                    selected={item.id === selectedGameId}
                    locked={locked}
                    consensus={consensusByGameId.get(item.id)}
                    extra={isAdmin && item.sport !== 'mlb' ? <StarButton gameId={item.id} gameType={item.sport} /> : undefined}
                    onOpen={() => (locked ? onLockedClick() : onSelectGame(item.id))}
                  />
                );
              })}
            </ul>
          </section>
        ))}

        {isFreemiumUser && sorted.length > FREE_GAMES && (
          <div style={{ padding: '14px 15px 0' }}><FreemiumUpgradeBanner totalGames={sorted.length} visibleGames={FREE_GAMES} /></div>
        )}
      </div>

      <Sheet menu open={sorting} onOpenChange={setSorting} title="Sort games">
        <SheetChoices label="Sort" options={sorts} value={sortKey} onChange={chooseSort} />
      </Sheet>
    </div>
  );
}
