import { useState } from 'react';
import { defaultLine } from '@/utils/mlbPlayerProps';
import { useQuery } from '@tanstack/react-query';
import { useAgentConsensus } from '@/features/games/hooks/useAgentConsensus';
import { useGamesFeed } from '@/features/games/hooks/useGamesFeed';
import { GameDetailPane } from '@/features/games/detail/GameDetailPane';
import type { GameFeedItem, GamesSport } from '@/features/games/types';
import { NbaPlayerPane } from '@/features/nbaProps/NbaPlayerPane';
import { num, propKey } from '@/features/nbaProps/nbaPropsApi';
import { useNflPropMatchupsPages } from '@/features/nflTools/propMatchups/hooks';
import { nbaSlateQuery } from '@/features/picks/picksData';
import { MlbPlayerPane } from '@/features/props/MlbPlayerPane';
import { NflPlayerPane } from '@/features/props/NflPlayerPane';
import { normalizeName } from '@/features/watchlist/bet';
import { useMLBPlayerPropsL10 } from '@/hooks/useMLBPlayerPropsL10';

const NONE: GameFeedItem[] = [];

function Loading() {
  return <div aria-hidden style={{ padding: '56px 0' }}>{[180, 90, 220].map((height) => <div key={height} className="wps-skeleton" style={{ height }} />)}</div>;
}

function Missing({ title, body, onRetry }: { title: string; body: string; onRetry: () => void }) {
  return (
    <div className="wps-empty" style={{ paddingTop: 120 }}>
      <strong>{title}</strong>
      <p>{body}</p>
      <button type="button" className="wps-btn" onClick={onRetry}>Try again</button>
    </div>
  );
}

/** The sport's own matchup page, the same one /games shows. */
export function GameResearch({ sport, gameId }: { sport: GamesSport; gameId: string }) {
  const feed = useGamesFeed(sport);
  const games = feed.data?.games ?? NONE;
  const consensus = useAgentConsensus(sport, games);
  const game = games.find((item) => item.id.toLowerCase() === gameId.toLowerCase());
  if (feed.isPending) return <Loading />;
  if (!game) {
    return feed.isError
      ? <Missing title="This matchup couldn't load" body="Check your connection and try again." onRetry={() => void feed.refetch()} />
      : <Missing title="This game is off the board" body="It started, was postponed, or left the current slate." onRetry={() => void feed.refetch()} />;
  }
  return <GameDetailPane sport={sport} game={game} extras={feed.data?.extras ?? {}} isFeedLoading={false} consensus={consensus.get(game.id)} />;
}

export interface PlayerTarget { sport: GamesSport; gameId: string; player: string; playerId: string | null; market: string; line: number | null }

function LineNote({ wanted, posted }: { wanted: number | null; posted: number | null }) {
  if (wanted === null || posted === wanted) return null;
  return (
    <p className="wps-note wps-moved" role="status">
      {posted === null ? `The ${wanted} line is no longer posted.` : `The line moved from ${wanted} to ${posted}.`}
    </p>
  );
}

const MISSING_PLAYER = { title: 'Market unavailable', body: "This player's market is no longer on the loaded slate." };

function NbaTarget({ target }: { target: PlayerTarget }) {
  const query = useQuery(nbaSlateQuery);
  const rows = query.data?.rows ?? [];
  const name = normalizeName(target.player);
  const mine = rows.filter((row) => row.market === target.market
    && (target.playerId ? String(row.athlete_id) === target.playerId : normalizeName(row.player_name ?? '') === name));
  const row = mine.find((item) => num(item.line) === target.line) ?? mine[0];
  const [chosen, setChosen] = useState<string | null>(null);
  if (query.isPending) return <Loading />;
  if (!row) return <Missing {...MISSING_PLAYER} onRetry={() => void query.refetch()} />;
  const id = chosen ?? propKey(row);
  return (
    <div className="flex h-full flex-col">
      {id === propKey(row) && <LineNote wanted={target.line} posted={num(row.line)} />}
      <div className="min-h-0 flex-1"><NbaPlayerPane id={id} onMarket={setChosen} /></div>
    </div>
  );
}

function NflTarget({ target }: { target: PlayerTarget }) {
  const query = useNflPropMatchupsPages();
  const name = normalizeName(target.player);
  const page = query.data?.find((player) => (target.playerId ? player.player_id === target.playerId : normalizeName(player.player_name) === name));
  const [market, setMarket] = useState(target.market);
  if (query.isPending) return <Loading />;
  const posted = page?.markets.find((item) => item.key === target.market);
  if (!page || !posted) return <Missing {...MISSING_PLAYER} onRetry={() => void query.refetch()} />;
  return (
    <div className="flex h-full flex-col">
      {market === target.market && <LineNote wanted={target.line} posted={posted.line} />}
      <div className="min-h-0 flex-1"><NflPlayerPane playerId={page.player_id} market={market} onMarket={setMarket} /></div>
    </div>
  );
}

function MlbTarget({ target }: { target: PlayerTarget }) {
  const gamePk = Number(target.gameId);
  const query = useMLBPlayerPropsL10(gamePk);
  const name = normalizeName(target.player);
  const row = query.data?.find((item) => item.market === target.market
    && (target.playerId ? String(item.player_id) === target.playerId : normalizeName(item.player_name) === name));
  if (query.isPending) return <Loading />;
  if (!row) return <Missing {...MISSING_PLAYER} onRetry={() => void query.refetch()} />;
  const posted = row.lines.find((entry) => entry.line === target.line)?.line ?? defaultLine(row.lines);
  return (
    <div className="flex h-full flex-col">
      <LineNote wanted={target.line} posted={posted} />
      <div className="min-h-0 flex-1"><MlbPlayerPane gamePk={gamePk} playerId={row.player_id} market={row.market} line={target.line} /></div>
    </div>
  );
}

/** The exact player and market that was tapped, never the props index. */
export function PlayerResearch({ target }: { target: PlayerTarget }) {
  const key = `${target.sport}|${target.player}|${target.market}|${target.line}`;
  if (target.sport === 'nba') return <NbaTarget key={key} target={target} />;
  if (target.sport === 'nfl') return <NflTarget key={key} target={target} />;
  if (target.sport === 'mlb') return <MlbTarget key={key} target={target} />;
  return <Missing title="No player page for this league yet" body="Player research covers NBA, NFL and MLB props." onRetry={() => window.location.reload()} />;
}
