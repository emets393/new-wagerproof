import { trackEvent } from '@/lib/mixpanel';
import * as React from 'react';
import { WidgetCard } from '@/components/ios';
import { americanText, decimalOdds } from '@/features/parlayGod/engine';
import type { GameFeedItem } from '@/features/games/types';
import { BetslipButtons } from './BetslipButtons';
import { orderedBooks, rowsForTarget } from './match';
import { openBetslip } from './openBetslip';
import { betslipUrl, type ParlayLegLink } from './parlayUrl';
import { preferredBookKeys } from './preferredBooks';
import type { BetslipLinkRow, BetslipSelection, BetslipSport } from './types';
import { BOOK_ORDER, BOOK_TITLES, isBetslipSport } from './types';
import { useBetslipLinks } from './useBetslipLinks';

interface LineChoice {
  id: string;
  market: 'spreads' | 'h2h' | 'totals';
  selection: BetslipSelection;
  title: string;
}

function choicesFor(game: GameFeedItem): LineChoice[] {
  return [
    { id: 'spreads-away', market: 'spreads', selection: 'away', title: `${game.awayTeam.abbrev} spread` },
    { id: 'spreads-home', market: 'spreads', selection: 'home', title: `${game.homeTeam.abbrev} spread` },
    { id: 'h2h-away', market: 'h2h', selection: 'away', title: `${game.awayTeam.abbrev} ML` },
    { id: 'h2h-home', market: 'h2h', selection: 'home', title: `${game.homeTeam.abbrev} ML` },
    { id: 'totals-over', market: 'totals', selection: 'over', title: 'Over' },
    { id: 'totals-under', market: 'totals', selection: 'under', title: 'Under' },
  ];
}

function estimateText(prices: number[]): string | null {
  if (prices.length === 0) return null;
  if (prices.length === 1) return prices[0] > 0 ? `+${prices[0]}` : `${prices[0]}`;
  const decimal = prices.reduce((acc, price) => acc * decimalOdds(price), 1);
  return `Est. ${americanText(decimal)}`;
}

export function BetslipGameLines({ game }: { game: GameFeedItem }) {
  const sport = game.sport;
  const query = useBetslipLinks(sport, game.id);
  const [selected, setSelected] = React.useState<string[]>([]);
  // One result per game lookup, even when every button is hidden.
  const reported = React.useRef<string>();
  React.useEffect(() => {
    if (!isBetslipSport(sport) || (!query.isSuccess && !query.isError)) return;
    const key = [sport, game.id, query.dataUpdatedAt, query.errorUpdatedAt].join('/');
    if (reported.current === key) return;
    reported.current = key;
    const books = new Set(choicesFor(game).flatMap(choice => rowsForTarget(query.data ?? [], {
      sport, gameId: game.id, market: choice.market, selection: choice.selection,
    }).map(row => row.bookmaker_key)));
    trackEvent('Sportsbook Coverage', {
      source: 'game', sport, available_books: books.size, failed_games: query.isError ? 1 : 0,
    });
  }, [game, sport, query.isSuccess, query.isError, query.dataUpdatedAt, query.errorUpdatedAt, query.data]);
  if (!isBetslipSport(sport)) return null;

  const rows = query.data || [];
  const choices = choicesFor(game).filter((choice) =>
    rowsForTarget(rows, {
      sport,
      gameId: game.id,
      market: choice.market,
      selection: choice.selection,
    }).length > 0,
  );
  if (choices.length === 0) return null;

  const picked = choices.filter((choice) => selected.includes(choice.id));

  return (
    <WidgetCard className="@xl:col-span-2" title="Bet this" headline="Opens the sportsbook with the selection already on the slip.">
      <div className="space-y-3">
        {/* Choices come in pairs (away and home, over and under), so each row of two is one market. */}
        <div className="grid gap-x-6 gap-y-4 @xl:grid-cols-2">
        {choices.map((choice) => (
          <div key={choice.id} className="space-y-1.5">
            <label className="flex items-center gap-2 text-sm font-semibold">
              <input
                type="checkbox"
                checked={selected.includes(choice.id)}
                onChange={() =>
                  setSelected((current) =>
                    current.includes(choice.id) ? current.filter((id) => id !== choice.id) : [...current, choice.id],
                  )
                }
              />
              {choice.title}
            </label>
            {picked.length <= 1 && (
              <BetslipButtons
                sport={sport}
                gameId={game.id}
                market={choice.market}
                selection={choice.selection}
                compact
              />
            )}
          </div>
        ))}
        </div>
        {picked.length >= 2 && <ParlayBar sport={sport} gameId={game.id} rows={rows} picked={picked} />}
      </div>
    </WidgetCard>
  );
}

function ParlayBar({
  sport,
  gameId,
  rows,
  picked,
}: {
  sport: BetslipSport;
  gameId: string;
  rows: BetslipLinkRow[];
  picked: LineChoice[];
}) {
  const preferred = preferredBookKeys();
  const preferredLaunch = BOOK_ORDER.filter((book) => preferred.has(book));
  const books = preferredLaunch.length > 0 ? preferredLaunch : BOOK_ORDER;

  return (
    <div className="space-y-2 rounded-lg border border-black/10 p-3 dark:border-white/10">
      <p className="text-xs text-muted-foreground">
        Combined price is an estimate. The sportsbook sets the final price, and same-game legs usually price lower.
      </p>
      <div className="flex flex-wrap gap-1.5">
        {books.map((book) => {
          const legs: ParlayLegLink[] = [];
          const prices: number[] = [];
          let eventLink: string | null = null;
          for (const choice of picked) {
            const match = orderedBooks(
              rowsForTarget(rows, {
                sport,
                gameId,
                market: choice.market,
                selection: choice.selection,
              }).filter((row) => row.bookmaker_key === book),
            )[0];
            if (!match) return null;
            legs.push({ bookmaker_key: book, sid: match.sid, link: match.link });
            if (match.price != null) prices.push(match.price);
            eventLink = eventLink || match.event_link;
          }
          const url = betslipUrl(book, legs);
          if (!url) return null;
          return (
            <button
              key={book}
              type="button"
              onClick={() => openBetslip(url, eventLink, book, legs.length)}
              className="rounded-md border border-black/10 bg-white/80 px-2 py-1 text-[11px] font-semibold dark:border-white/10 dark:bg-white/10"
            >
              {BOOK_TITLES[book]} · {estimateText(prices)}
            </button>
          );
        })}
      </div>
    </div>
  );
}
