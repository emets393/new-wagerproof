import { ChevronRight } from 'lucide-react';
import { Link } from 'react-router-dom';
import { useGamesFeed } from '@/features/games/hooks/useGamesFeed';
import type { GameFeedItem } from '@/features/games/types';
import { useNflPropMatchupsPages } from '@/features/nflTools/propMatchups/hooks';
import { propBets } from '@/features/picks/buildPicks';
import { formatLine, formatOdds, normalizeName } from '@/features/watchlist/bet';
import { SaveCell } from '@/features/watchlist/SaveButton';
import { nflCandidate } from '@/features/props/NflPlayerPane';
import { feedSport, trendBets, trendGame } from '../trendBets';
import type { OutliersTrendsCard, OutliersTrendsGame, OutliersTrendsSport } from '../types';

const NONE: GameFeedItem[] = [];

/** Save today's line and open the research behind a trend. Rendered only inside the open sheet, so a rail never loads feeds. */
export function TrendActions({ card, sport, game }: { card: OutliersTrendsCard; sport: OutliersTrendsSport; game?: OutliersTrendsGame }) {
  const league = feedSport(sport);
  const games = useGamesFeed(league).data?.games ?? NONE;
  const isPlayer = card.subjectKind === 'player';
  const pages = useNflPropMatchupsPages(undefined, isPlayer && league === 'nfl').data;
  const item = trendGame(sport, card, game, games);

  const page = isPlayer ? pages?.find((player) => player.player_id === card.playerId || normalizeName(player.player_name) === normalizeName(card.subjectName)) : undefined;
  const candidate = page ? nflCandidate(page, card.marketKey) : null;
  const sides = candidate ? propBets(candidate, games) : null;
  const bets = isPlayer ? (sides ? [sides.over, sides.under] : []) : item ? trendBets(card, game, item) : [];
  if (!item && !page) return null;
  return (
    <div>
      {bets.length > 0 && (
        <div className="wps-trend-bets">
          {bets.map((bet) => (
            <SaveCell key={bet.id} bet={bet}>
              <span>{bet.side === 'over' || bet.side === 'under' ? `${bet.side === 'over' ? 'Over' : 'Under'} ${bet.line}` : `${bet.side === 'home' ? bet.homeAbbr : bet.awayAbbr} ${bet.line === null ? 'ML' : formatLine(bet.line)}`}</span>
              {bet.price !== null && <span className="wps-dim">{formatOdds(bet.price)}</span>}
            </SaveCell>
          ))}
        </div>
      )}
      <Link
        className="wps-option wps-trend-open"
        to={page ? `/props?sport=nfl&player=${encodeURIComponent(page.player_id)}&market=${encodeURIComponent(card.marketKey)}` : `/games?sport=${league}&game=${encodeURIComponent(item!.id)}`}
      >
        {page ? 'Open player research' : 'Open matchup'}<ChevronRight size={18} aria-hidden />
      </Link>
    </div>
  );
}
