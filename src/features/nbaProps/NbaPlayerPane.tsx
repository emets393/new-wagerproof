import { useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useGamesFeed } from '@/features/games/hooks/useGamesFeed';
import { propBets } from '@/features/picks/buildPicks';
import { nbaCandidate, nbaSlateQuery } from '@/features/picks/picksData';
import { athleteNames, NbaPropDetail, playerMarkets } from './NbaPropsBoard';
import { propKey } from './nbaPropsApi';

/** One player's market with its research. Used by the props board, Picks and Search. */
export function NbaPlayerPane({ id, onMarket }: { id: string; onMarket: (id: string) => void }) {
  const { data } = useQuery(nbaSlateQuery);
  const games = useGamesFeed('nba').data?.games;
  const row = data?.rows.find((item) => propKey(item) === id);
  const names = useMemo(() => athleteNames(data?.rows ?? []), [data]);
  if (!data || !row) return null;
  const candidate = nbaCandidate(row, data.defs);
  return (
    <NbaPropDetail
      key={id}
      row={row}
      defs={data.defs}
      siblings={playerMarkets(data.rows, row)}
      names={names}
      onMarket={onMarket}
      bets={candidate && games ? propBets(candidate, games) : null}
    />
  );
}
