import { useMemo } from 'react';
import { BetslipButtons } from '@/features/betslip/BetslipButtons';
import { useGamesFeed } from '@/features/games/hooks/useGamesFeed';
import {
  quotesForPlayer, slateContextFacts, useNflPropBooks, useNflPropMatchupsPages, useNflPropSpotlight, useNflPropTrendsBatch, useNflSlateLines,
} from '@/features/nflTools/propMatchups/hooks';
import { LivePropCard } from '@/features/nflTools/propMatchups/card/library/liveCard';
import { SpotlightPickCard } from '@/features/nflTools/propMatchups/card/SpotlightPickCard';
import { bestMarket } from '@/features/nflTools/propMatchups/propLean';
import { propBets, type PropCandidate } from '@/features/picks/buildPicks';
import type { NflPropPlayerPage } from '@/features/propBreakdown/types';
import { SaveCell } from '@/features/watchlist/SaveButton';
import { etDate } from '@/features/watchlist/bet';

/** A posted NFL line as a Watchlist candidate. Null when no line is up. */
export function nflCandidate(page: NflPropPlayerPage, marketKey: string | null): PropCandidate | null {
  const market = page.markets.find((item) => item.key === marketKey);
  if (!market || market.line === null || market.status !== 'posted') return null;
  return {
    sport: 'nfl', gameId: null, teams: [page.team, page.opponent],
    gameDate: page.kickoff ? etDate(new Date(page.kickoff)) : '', startsAt: page.kickoff,
    player: page.player_name, playerId: page.player_id, headshot: page.headshot_url, playerTeam: page.team,
    market: market.key, marketLabel: market.label, line: market.line, side: null,
    overPrice: market.over_price, underPrice: market.under_price, values: [], reason: null,
  };
}

/** One player's NFL market with its research. Used by the props board, Picks and Search. */
export function NflPlayerPane({ playerId, market, onMarket }: { playerId: string; market: string | null; onMarket: (market: string) => void }) {
  const pages = useNflPropMatchupsPages().data;
  const page = pages?.find((player) => player.player_id === playerId);
  const spotlight = useNflPropSpotlight(page?.season, page?.week).data;
  const lines = useNflSlateLines(page?.season, page?.week).data;
  const books = useNflPropBooks(page?.season, page?.week).data;
  const ids = useMemo(() => [playerId], [playerId]);
  const trends = useNflPropTrendsBatch(ids).data;
  const games = useGamesFeed('nfl').data?.games;
  const quotes = useMemo(() => quotesForPlayer(books, page?.player_id, page?.markets ?? []), [books, page]);
  if (!page) return null;
  const picks = (spotlight ?? []).filter((pick) => pick.player_id === playerId).sort((a, b) => (a.board_rank ?? 99) - (b.board_rank ?? 99));
  const active = market ?? picks[0]?.market ?? bestMarket(page)?.market ?? page.markets.find((item) => item.status === 'posted')?.key ?? null;
  const candidate = nflCandidate(page, active);
  const bets = candidate && games ? propBets(candidate, games) : null;
  return (
    <div className="h-full overflow-y-auto px-3 py-4">
      <div className="wps-player-head">
        <div>
          <h2>{page.player_name}</h2>
          <span className="text-sm text-muted-foreground">{page.position} · {page.team} vs {page.opponent}</span>
        </div>
        {bets && (['over', 'under'] as const).map((side) => (
          <SaveCell key={side} bet={bets[side]}><span>{side === 'over' ? 'Over' : 'Under'} {bets[side].line}</span></SaveCell>
        ))}
      </div>
      {picks.filter((pick) => pick.market === active).map((pick) => (
        <div key={`${pick.market}-${pick.side}`} className="mb-4"><SpotlightPickCard pick={pick} /></div>
      ))}
      {active && (
        <div className="mb-3">
          <BetslipButtons sport="nfl" market={active} selection={bestMarket(page)?.direction === 'under' ? 'under' : 'over'} player={page.player_name} />
        </div>
      )}
      <LivePropCard
        page={page}
        marketKey={active}
        onMarket={onMarket}
        books={quotes}
        log={trends?.[playerId]?.recent_game_log ?? null}
        facts={slateContextFacts(page, lines ?? [])}
      />
    </div>
  );
}
