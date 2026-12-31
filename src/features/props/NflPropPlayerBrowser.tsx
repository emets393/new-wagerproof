import * as React from 'react';
import { useIsDesktopSplit } from '@/components/layout/SplitViewLayout';
import { MenuPill, Pill } from '@/components/surface/FeedControls';
import { compactMarketLabel } from '@/features/nflTools/propMatchups/NflPropPlayerCard';
import type { NflPropGameFeedItem } from '@/features/nflTools/propMatchups/model';
import { browseNflPropPlayers } from '@/features/nflTools/propMatchups/model';
import { bestMarket } from '@/features/nflTools/propMatchups/propLean';
import type { NflPropPlayerPage } from '@/features/propBreakdown/types';
import { sportsbookMarkUrl } from '@/features/games/detail/sportsbooks/marks';
import { sportsbookName } from '@/features/games/detail/sportsbooks/quotes';
import type { NflPropBookQuote } from '@/features/nflTools/propMatchups/hooks';
import { getNflLinesCity } from '@/utils/nflTeamAssets';
import { PropRow, PropsEmpty, PropsListFrame } from './PropsList';
import type { PropsRail, PropsSport } from './usePropsUrlState';

const LISTS: Array<{ value: PropsRail; label: string }> = [
  { value: 'spotlight', label: 'Spotlight' },
  { value: 'leans', label: 'Leans' },
  { value: 'all', label: 'All players' },
];

function formatLine(value: number): string {
  return Number.isInteger(value) ? String(value) : value.toFixed(1);
}

type SpotlightListPick = {
  nFor: number;
  nAgainst: number;
  market?: string;
  side?: string;
  line?: number | null;
  label?: string;
};

function american(price: number): string {
  const rounded = Math.round(price);
  if (rounded > 0) return `+${rounded}`;
  if (rounded < 0) return `\u2212${Math.abs(rounded)}`;
  return '0';
}

/** The bet on the card: best book for the side, its line, and its price. */
export function listedOffer(
  side: 'over' | 'under' | null,
  market: { line: number | null; over_price: number | null; under_price: number | null } | undefined,
  quote?: NflPropBookQuote | null,
): { book: string | null; line: string | null; price: string | null } {
  const read = (which: 'over' | 'under') => {
    const fromBook = which === 'under'
      ? { book: quote?.underBook ?? null, line: quote?.underLine ?? null, price: quote?.underPrice ?? null }
      : { book: quote?.overBook ?? null, line: quote?.overLine ?? null, price: quote?.overPrice ?? null };
    return {
      book: fromBook.book,
      line: fromBook.line ?? market?.line ?? null,
      price: fromBook.price ?? (which === 'under' ? market?.under_price ?? null : market?.over_price ?? null),
    };
  };
  const chosen = side === 'under' ? read('under') : side === 'over' ? read('over') : (read('over').book || read('over').price != null ? read('over') : read('under'));
  return {
    book: chosen.book,
    line: chosen.line == null ? null : formatLine(chosen.line),
    price: chosen.price == null ? null : american(chosen.price),
  };
}

export function kickoffLabel(iso: string | null | undefined): string | null {
  if (!iso) return null;
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return null;
  return date.toLocaleString('en-US', {
    weekday: 'short',
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
    timeZone: 'America/New_York',
  });
}

export function pillText(player: NflPropPlayerPage, pick?: SpotlightListPick): { market: string | null; line: string } {
  if (pick?.market && pick.side && pick.label) {
    const label = compactMarketLabel(pick.label);
    if (pick.line == null) {
      const side = pick.side === 'under' ? 'Under' : 'Over';
      return { market: pick.market, line: `${label} ${side}` };
    }
    const side = pick.side === 'under' ? 'U' : 'O';
    return { market: pick.market, line: `${label} ${side}${formatLine(pick.line)}` };
  }
  const best = bestMarket(player);
  const market = best
    ? player.markets.find((row) => row.key === best.market)
    : player.markets.find((row) => row.status === 'posted');
  if (!market) return { market: null, line: player.position };
  const label = compactMarketLabel(market.label);
  if (!best || best.direction === 'split') {
    return { market: market.key, line: market.line == null ? label : `${label} ${formatLine(market.line)}` };
  }
  const side = best.direction === 'under' ? 'U' : 'O';
  const line = market.line == null ? label : `${label} ${side}${formatLine(market.line)}`;
  return { market: market.key, line };
}

export function NflPropPlayerBrowser({
  players,
  games,
  gameIdByPlayer,
  spotlightRank,
  leanIds,
  spotlightRecord,
  books,
  rail,
  onRail,
  selectedPlayerId,
  onSelectPlayer,
  onSportChange,
  isLoading,
  onRefresh,
  tools,
}: {
  players: NflPropPlayerPage[];
  games: NflPropGameFeedItem[];
  gameIdByPlayer: ReadonlyMap<string, string>;
  spotlightRank: ReadonlyMap<string, number>;
  leanIds: ReadonlySet<string>;
  spotlightRecord: ReadonlyMap<string, SpotlightListPick & { rank?: number }>;
  books?: ReadonlyMap<string, NflPropBookQuote>;
  rail: PropsRail;
  onRail: (rail: PropsRail) => void;
  selectedPlayerId: string | null;
  onSelectPlayer: (playerId: string, options?: { replace?: boolean; market?: string | null; gameId?: string | null; rail?: PropsRail }) => void;
  onSportChange: (sport: PropsSport) => void;
  isLoading: boolean;
  onRefresh: () => void;
  tools?: React.ReactNode;
}) {
  const [searchText, setSearchText] = React.useState('');
  const searching = searchText.trim().length > 0;
  const visible = React.useMemo(
    () => browseNflPropPlayers(players, rail, searchText, spotlightRank, getNflLinesCity, leanIds, gameIdByPlayer),
    [gameIdByPlayer, leanIds, players, rail, searchText, spotlightRank],
  );

  // Before a week's spotlight is chosen the list opens on every player instead of nothing.
  const noSpotlight = rail === 'spotlight' && !isLoading && players.length > 0 && spotlightRank.size === 0;
  React.useEffect(() => { if (noSpotlight) onRail('all'); }, [noSpotlight, onRail]);

  // A desktop always has a player open beside the list.
  const isDesktop = useIsDesktopSplit();
  const first = visible[0]?.player_id;
  React.useEffect(() => {
    if (isDesktop && !isLoading && !noSpotlight && !selectedPlayerId && first) onSelectPlayer(first, { replace: true });
  }, [first, isDesktop, isLoading, noSpotlight, onSelectPlayer, selectedPlayerId]);

  const emptyTitle = searching
    ? 'No players match that search'
    : rail === 'spotlight'
      ? 'No spotlight picks this week'
      : rail === 'leans'
        ? 'No unanimous leans this week'
        : 'No players in this list';

  const game = games.find((item) => rail === `g:${item.id}`);
  return (
    <PropsListFrame
      sport="nfl" onSport={onSportChange} query={searchText} onQuery={setSearchText} placeholder="Search players"
      onRefresh={onRefresh} loading={isLoading} tools={tools}
      pills={(
        <>
          {LISTS.map((list) => <Pill key={list.value} all={list.value === 'all'} on={rail === list.value} onClick={() => onRail(list.value)}>{list.label}</Pill>)}
          {games.length > 0 && (
            <MenuPill
              label={game ? `${game.away.abbrev} @ ${game.home.abbrev}` : 'Matchup'} active={Boolean(game)} value={rail}
              options={games.map((item) => ({ value: `g:${item.id}`, label: `${item.away.abbrev} @ ${item.home.abbrev}` }))}
              onChange={(value) => onRail(value as PropsRail)}
            />
          )}
        </>
      )}
    >
      {visible.length === 0 ? (
        <PropsEmpty title={emptyTitle} body={searching ? 'Try a different name or team.' : 'Players show up once the weekly slate is generated.'} />
      ) : (
        <ul className="wps-rows" aria-label="Players">
          {visible.map((player) => {
          const pill = pillText(player, spotlightRecord.get(player.player_id));
          const scored = bestMarket(player);
          const spotlight = spotlightRank.has(player.player_id);
          const record = spotlightRecord.get(player.player_id);
          const side = record?.side === 'over' || record?.side === 'under'
            ? record.side
            : scored?.direction === 'over' || scored?.direction === 'under'
              ? scored.direction
              : null;
          const posted = pill.market ? player.markets.find((row) => row.key === pill.market) : undefined;
          const offer = listedOffer(side, posted, pill.market ? books?.get(`${player.player_id}:${pill.market}`) : undefined);
          const bookSrc = sportsbookMarkUrl(offer.book);
          const when = kickoffLabel(player.kickoff);
          const gameId = gameIdByPlayer.get(player.player_id) ?? null;
          const open = () => {
            onSelectPlayer(player.player_id, {
              ...(pill.market ? { market: pill.market } : {}),
              gameId,
              ...(searching && gameId ? { rail: `g:${gameId}` } : {}),
            });
            if (searching) setSearchText('');
          };
          return (
              <PropRow
                key={player.player_id}
                id={player.player_id}
                name={player.player_name}
                photo={player.headshot_url}
                fallback={player.position}
                bet={pill.line}
                meta={[`${player.team} vs ${player.opponent}`, when].filter(Boolean).join(' · ')}
                // A price belongs to its own number, so the book's line shows whenever it differs from the pick's.
                price={offer.line && !pill.line.endsWith(offer.line) ? [offer.line, offer.price].filter(Boolean).join(' · ') : offer.price}
                book={bookSrc ? <img src={bookSrc} alt={offer.book ? sportsbookName(offer.book) : ''} /> : offer.book ? <small>{sportsbookName(offer.book)}</small> : null}
                spotlight={spotlight}
                badge={scored?.lean ? `All ${scored.populated} readings point ${scored.direction}` : null}
                selected={player.player_id === selectedPlayerId}
                onOpen={open}
              />
            );
          })}
        </ul>
      )}
    </PropsListFrame>
  );
}
