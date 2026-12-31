import * as React from 'react';
import { StaggeredItem } from '@/components/ios';
import { Sheet, SheetChoices } from '@/components/surface/Sheet';
import { groupMlbToolGamesByDate, searchMlbToolGames } from '@/features/mlbTools/shared/feedUtils';
import type { MlbToolFeedItem } from '@/features/mlbTools/shared/types';
import { PropsEmpty, PropsListFrame } from './PropsList';
import type { PropsSport } from './usePropsUrlState';

export type PropsSortKey = 'time' | 'away' | 'home';

const SORT_OPTIONS: { value: PropsSortKey; label: string }[] = [
  { value: 'time', label: 'Game time' },
  { value: 'away', label: 'Away team' },
  { value: 'home', label: 'Home team' },
];

interface PropsFeedPanelProps<T extends MlbToolFeedItem> {
  sport: PropsSport;
  onSportChange: (sport: PropsSport) => void;
  games: T[];
  isLoading: boolean;
  errorMessage?: string | null;
  onRefresh: () => void;
  selectedGameId: string | null;
  onSelectGame: (id: string) => void;
  renderCard: (game: T, isSelected: boolean) => React.ReactNode;
  footnote?: React.ReactNode;
  emptyTitle: string;
  emptyBody: string;
}

/** The MLB props slate, by game. */
export function PropsFeedPanel<T extends MlbToolFeedItem>({
  sport,
  onSportChange,
  games,
  isLoading,
  errorMessage,
  onRefresh,
  selectedGameId,
  onSelectGame,
  renderCard,
  footnote,
  emptyTitle,
  emptyBody,
}: PropsFeedPanelProps<T>) {
  const [searchText, setSearchText] = React.useState('');
  const [sortKey, setSortKey] = React.useState<PropsSortKey>('time');
  const [sorting, setSorting] = React.useState(false);
  const searching = searchText.trim().length > 0;

  const visible = React.useMemo(() => {
    const searched = searchMlbToolGames(games, searchText);
    return [...searched].sort((a, b) => {
      if (sortKey === 'away') return a.away.name.localeCompare(b.away.name);
      if (sortKey === 'home') return a.home.name.localeCompare(b.home.name);
      return a.timeSortKey.localeCompare(b.timeSortKey);
    });
  }, [games, searchText, sortKey]);
  const groups = React.useMemo(
    () => sortKey === 'time' ? groupMlbToolGamesByDate(visible) : null,
    [sortKey, visible],
  );

  let cardIndex = -1;
  const renderItem = (game: T) => {
    cardIndex += 1;
    return (
      <StaggeredItem key={game.id} index={cardIndex}>
        {renderCard(game, game.id === selectedGameId)}
      </StaggeredItem>
    );
  };

  return (
    <>
      <PropsListFrame
        sport={sport} onSport={onSportChange} query={searchText} onQuery={setSearchText} placeholder="Search teams"
        onSort={() => setSorting(true)} sorted={sortKey !== 'time'} onRefresh={onRefresh} loading={isLoading} error={errorMessage}
      >
        {footnote && <p className="wps-foot">{footnote}</p>}
        {visible.length === 0 ? (
          errorMessage ? null : <PropsEmpty title={searching ? 'No teams match that search' : emptyTitle} body={searching ? 'Try a different team name or abbreviation.' : emptyBody} />
        ) : groups ? groups.map((group) => (
          <section key={group.date || 'unknown'}>
            <div className="wps-section"><h2 className="wps-h2">{group.label}</h2></div>
            <div className="space-y-2 px-3">{group.games.map(renderItem)}</div>
          </section>
        )) : <div className="space-y-2 px-3 pt-3">{visible.map(renderItem)}</div>}
      </PropsListFrame>
      <Sheet menu open={sorting} onOpenChange={setSorting} title="Sort games">
        <SheetChoices label="Sort" options={SORT_OPTIONS} value={sortKey} onChange={(value) => setSortKey(value as PropsSortKey)} />
      </Sheet>
    </>
  );
}
