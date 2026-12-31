import { useMemo } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Layers } from 'lucide-react';
import { WidgetCard } from '@/components/ios';
import { MarketMark, marketKind } from '@/components/surface/MarketMark';
import { collegeFootballSupabase } from '@/integrations/supabase/college-football-client';
import { resolveNflPropPagesWeek } from '@/features/games/api/footballSlate';
import { useNflPropTrendsBatch } from '@/features/nflTools/propMatchups/hooks';
import { americanText, decimalOdds } from '@/features/parlayGod/engine';
import { nflPropLegs } from '@/features/parlayGod/nflPropLegs';
import { ProGate } from '@/features/parlayGod/ProGate';
import { cfbSameGame, nbaSameGame, nflSameGame, type CfbPickRow, type SameGameCard } from '@/features/parlayGod/sameGame';
import { shortTitle } from '@/features/picks/format';
import { nbaSlateQuery } from '@/features/picks/picksData';
import type { NflPropPlayerPage } from '@/features/propBreakdown/types';
import { formatOdds } from '@/features/watchlist/bet';
import { SaveTicketButton } from '@/features/watchlist/SaveButton';
import { fetchCfbSportsbookOdds, useSportsbookPreference } from '../sportsbooks';
import type { GameFeedItem } from '../../types';

const STALE = 5 * 60_000;

function Ticket({ card }: { card: SameGameCard }) {
  const pays = card.legs.reduce((total, { bet }) => total * decimalOdds(bet.price!), 1);
  return (
    <div className="wps-sgp">
      <ul className="wps-legs">
        {card.legs.map(({ bet, note }) => (
          <li key={bet.id}>
            <MarketMark kind={marketKind(bet.market, bet.side)} />
            <span>{shortTitle(bet)}<small className="wps-dim">{note}</small></span>
            <span className="wps-num">{formatOdds(bet.price)}</span>
          </li>
        ))}
      </ul>
      <dl className="wps-stats">
        <div><dt>Est. odds</dt><dd>{americanText(pays).replace('-', '−')}</dd></div>
        <div><dt>Implied chance</dt><dd>{(100 / pays).toFixed(1)}%</dd></div>
        <div><dt>$100 to win</dt><dd>${Math.round((pays - 1) * 100).toLocaleString('en-US')}</dd></div>
      </dl>
      <div className="wps-sgp-foot">
        <p className="wps-dim">Estimate from individual {card.book ? `${card.book} ` : ''}prices. A sportsbook’s same-game price will differ.</p>
        <SaveTicketButton legs={card.legs.map((leg) => leg.bet)} book={card.book} />
      </div>
    </div>
  );
}

/** Nothing shows unless the game really has a ticket, the same as the native card. */
function SameGameParlay({ cards }: { cards: SameGameCard[] }) {
  if (!cards.length) return null;
  return (
    <WidgetCard icon={<Layers />} title="Same Game Parlay">
      <ProGate title="Same Game Parlay" minHeight={200}>
        <div className="wps wps-embed wps-sgps">{cards.map((card) => <Ticket key={card.legs.map((leg) => leg.bet.id).join()} card={card} />)}</div>
      </ProGate>
    </WidgetCard>
  );
}

export function NbaSameGameParlay({ game }: { game: GameFeedItem }) {
  const { data } = useQuery(nbaSlateQuery);
  return <SameGameParlay cards={useMemo(() => (data ? nbaSameGame(game, data.rows, data.defs) : []), [data, game])} />;
}

export function CfbSameGameParlay({ game }: { game: GameFeedItem }) {
  const { selectedKeys } = useSportsbookPreference();
  const raw = game.raw as { game_id?: string | number | null; kickoff?: string | null };
  const gameId = raw.game_id == null ? '' : String(raw.game_id);
  const { data } = useQuery({
    queryKey: ['same-game', 'cfb', gameId],
    enabled: gameId !== '',
    staleTime: STALE,
    queryFn: async () => {
      const [picks, odds] = await Promise.all([
        collegeFootballSupabase.from('cfb_slate_picks').select('card_group,pick_side,conviction,has_play,display_only,is_mammoth')
          .eq('game_id', gameId).order('sort_order', { ascending: true }),
        fetchCfbSportsbookOdds({ gameId, awayTeam: game.awayTeam.name, homeTeam: game.homeTeam.name, kickoff: raw.kickoff || game.timeSortKey }),
      ]);
      if (picks.error) throw picks.error;
      return { rows: (picks.data ?? []) as CfbPickRow[], odds };
    },
  });
  return <SameGameParlay cards={useMemo(() => (data ? cfbSameGame(game, data.rows, data.odds, selectedKeys) : []), [data, game, selectedKeys])} />;
}

export function NflSameGameParlay({ game }: { game: GameFeedItem }) {
  const teams = [game.awayTeam.abbrev, game.homeTeam.abbrev];
  const { data: players } = useQuery({
    queryKey: ['same-game', 'nfl', ...teams],
    staleTime: STALE,
    queryFn: async () => {
      const { season, week } = await resolveNflPropPagesWeek();
      const { data, error } = await collegeFootballSupabase
        .from('nfl_prop_player_pages')
        .select('player_id,player_name,team,opponent,is_home,kickoff,headshot_url,markets')
        .eq('season', season).eq('week', week).in('team', teams);
      if (error) throw error;
      // The props slate can be on another week. Both teams have to match before a line belongs to this game.
      return ((data ?? []) as unknown as NflPropPlayerPage[])
        .filter((row) => Array.isArray(row.markets) && teams.includes(row.team) && teams.includes(row.opponent) && row.team !== row.opponent);
    },
  });
  const ids = useMemo(() => (players ?? []).map((player) => player.player_id), [players]);
  const { data: trends } = useNflPropTrendsBatch(ids);
  return <SameGameParlay cards={useMemo(() => (players && trends ? nflSameGame(game, nflPropLegs(players, trends, game.id)) : []), [players, trends, game])} />;
}
