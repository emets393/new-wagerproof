import { useMemo } from 'react';
import { useNavigate } from 'react-router-dom';
import { sortGames } from '@/features/games/api/shared';
import { MatchupRow } from '@/features/games/components/MatchupRow';
import { useAgentConsensus } from '@/features/games/hooks/useAgentConsensus';
import { GAMES_SPORTS, SPORT_LABELS, type GameFeedItem, type GamesSport } from '@/features/games/types';
import { gameKey, normalizeName } from '@/features/watchlist/bet';
import { PAYWALL_ROUTE } from '@/lib/routes';
import { formatDateGroupLabel } from '@/features/games/api/shared';

export const MATCHUP_SORTS = [
  { value: 'time', label: 'Time' },
  { value: 'ml', label: 'Moneyline value' },
  { value: 'spread', label: 'Spread value' },
  { value: 'ou', label: 'O/U value' },
  { value: 'signals', label: 'Signals' },
];

export function arrangeMatchups(games: GameFeedItem[], query: string, sort: string): GameFeedItem[] {
  const words = normalizeName(query).split(' ').filter(Boolean);
  const found = games.filter((game) => {
    const text = normalizeName([game.awayTeam.name, game.awayTeam.abbrev, game.homeTeam.name, game.homeTeam.abbrev].join(' '));
    return words.every((word) => text.includes(word));
  });
  const ordered = sortGames(found, sort === 'signals' ? 'time' : sort as 'time', false, '');
  return sort === 'signals' ? [...ordered].sort((a, b) => (b.signalCount ?? 0) - (a.signalCount ?? 0)) : ordered;
}

/** Free accounts open the first two games of each league, the same two /games leaves unlocked. */
export const freeGameKeys = (games: GameFeedItem[]) => new Set(GAMES_SPORTS.flatMap((sport) =>
  arrangeMatchups(games.filter((game) => game.sport === sport), '', 'time').slice(0, 2).map(gameIdKey)));
const gameIdKey = (game: GameFeedItem) => gameKey({ sport: game.sport, gameId: game.id });

function League({ sport, games, selected, free, onOpen }: {
  sport: GamesSport; games: GameFeedItem[]; selected: string | null; free: Set<string> | null; onOpen: (id: string) => void;
}) {
  const consensus = useAgentConsensus(sport, games);
  const navigate = useNavigate();
  let date = '';
  return (
    <section>
      <div className="wps-section"><h2 className="wps-h2">{SPORT_LABELS[sport]}</h2><span className="wps-dim">{games.length} game{games.length === 1 ? '' : 's'}</span></div>
      <ul className="wps-rows">
        {games.map((game) => {
          const id = `${gameKey({ sport, gameId: game.id })}|game`;
          const locked = free !== null && !free.has(gameIdKey(game));
          const heading = game.gameDate !== date ? formatDateGroupLabel(game.gameDate) : null;
          date = game.gameDate;
          return [
            heading && <li key={`${id}-date`} className="wps-dateline">{heading}</li>,
            <MatchupRow key={id} item={game} selected={selected === id} locked={locked} consensus={consensus.get(game.id)} onOpen={() => (locked ? navigate(PAYWALL_ROUTE) : onOpen(id))} />,
          ];
        })}
      </ul>
    </section>
  );
}

/** Home's second mode: every posted game, by league. */
export function MatchupsList({ games, sport, query, sort, selected, free, onOpen }: {
  games: GameFeedItem[]; sport: GamesSport | 'all'; query: string; sort: string; selected: string | null; /** The games a free account can open. Null means all of them. */ free: Set<string> | null; onOpen: (id: string) => void;
}) {
  const leagues = useMemo(() => GAMES_SPORTS.filter((item) => sport === 'all' || item === sport)
    .map((item) => ({ sport: item, games: arrangeMatchups(games.filter((game) => game.sport === item), query, sort) }))
    .filter((league) => league.games.length), [games, sport, query, sort]);
  if (!leagues.length) {
    return <div className="wps-empty"><strong>No matchups</strong><p>{query ? 'No team matches that search.' : 'Nothing is on the current slate.'}</p></div>;
  }
  return leagues.map((league) => <League key={league.sport} {...league} selected={selected} free={free} onOpen={onOpen} />);
}
