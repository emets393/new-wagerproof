import { PlayerPropDetail } from '@/components/mlb/player-props/PlayerPropDetail';
import { useGamesFeed } from '@/features/games/hooks/useGamesFeed';
import { propBets } from '@/features/picks/buildPicks';
import { SaveButton } from '@/features/watchlist/SaveButton';
import { useMLBPlayerPropsL10 } from '@/hooks/useMLBPlayerPropsL10';
import { useTodaysMatchupGames } from '@/hooks/useTodaysMatchupGames';
import { mlbHeadshotUrl } from '@/utils/mlbPitcherMatchups';
import { mlbCandidate } from './mlbCandidate';

// Only the batter splits read benchmarks, and `isPitcher` below turns those off: they need the matchup page's data.
const NO_BENCHMARKS = {} as React.ComponentProps<typeof PlayerPropDetail>['benchmarks'];

/** One MLB player's market with its research. Used by Search and saved picks. */
export function MlbPlayerPane({ gamePk, playerId, market, line }: { gamePk: number; playerId: number; market: string; line: number | null }) {
  const props = useMLBPlayerPropsL10(gamePk).data;
  const game = useTodaysMatchupGames().data?.find((item) => item.game_pk === gamePk);
  const games = useGamesFeed('mlb').data?.games;
  const row = props?.find((item) => item.player_id === playerId);
  if (!props || !row || !game) return null;
  return (
    <div className="mx-auto h-full max-w-2xl overflow-y-auto px-4 py-5">
      <header className="flex items-center gap-4 pb-4">
        <img src={mlbHeadshotUrl(playerId, 213)} alt="" className="h-16 w-16 rounded-full bg-muted object-cover" />
        <div>
          <h2 className="text-xl font-bold">{row.player_name}</h2>
          <p className="text-sm text-muted-foreground">{game.away_abbr} @ {game.home_abbr}</p>
        </div>
      </header>
      <PlayerPropDetail
        key={`${playerId}|${market}|${line}`}
        playerProps={props}
        playerId={playerId}
        playerName={row.player_name}
        opposingStarterName=""
        opposingStarterHand="R"
        opposingArchetype={null}
        benchmarks={NO_BENCHMARKS}
        isPitcher
        initialMarket={market}
        initialLine={line}
        lineActions={(active, at) => {
          const candidate = mlbCandidate(active, game, at);
          const bets = candidate && games ? propBets(candidate, games) : null;
          return bets && (
            <div className="wps-saveline" style={{ margin: 0 }}>
              {(['over', 'under'] as const).map((side) => <span key={side}><span>{side === 'over' ? 'Over' : 'Under'} {at}</span><SaveButton bet={bets[side]} /></span>)}
            </div>
          );
        }}
      />
    </div>
  );
}
