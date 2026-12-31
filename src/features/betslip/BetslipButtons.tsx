import { buttonLabel, hidesBetslipButton, orderedBooks, rowsForTarget } from './match';
import { openBetslip } from './openBetslip';
import { preferredBookKeys } from './preferredBooks';
import type { BetslipSelection, BetslipSport, BetslipTarget } from './types';
import { isBetslipSport } from './types';
import { useBetslipLinks, useResolvedBetslipGameId } from './useBetslipLinks';

export function BetslipButtons({
  sport,
  gameId,
  market,
  selection,
  player,
  label,
  betType,
  period,
  compact = false,
}: {
  sport: string;
  gameId?: string | null;
  market: string;
  selection: BetslipSelection;
  player?: string | null;
  label?: string | null;
  betType?: string | null;
  period?: string | null;
  compact?: boolean;
}) {
  const resolved = useResolvedBetslipGameId(sport, gameId, player);
  const liveGameId = gameId || resolved.data || null;
  const query = useBetslipLinks(sport, liveGameId);

  if (!isBetslipSport(sport)) return null;
  if (hidesBetslipButton({ betType, period, selection: label, label })) return null;
  if (query.isLoading || resolved.isLoading) return null;

  const target: BetslipTarget = {
    sport: sport as BetslipSport,
    gameId: String(liveGameId || ''),
    market,
    selection,
    player: player || undefined,
    label: label || undefined,
  };
  const rows = orderedBooks(rowsForTarget(query.data || [], target), preferredBookKeys());
  if (rows.length === 0) return null;

  return (
    <div className={`flex flex-wrap gap-1.5 ${compact ? '' : 'pt-1'}`}>
      {rows.map((row) => (
        <button
          key={`${row.bookmaker_key}-${row.sid}`}
          type="button"
          onClick={(event) => {
            event.stopPropagation();
            openBetslip(row.link, row.event_link, row.bookmaker_key);
          }}
          className="rounded-md border border-black/10 bg-white/80 px-2 py-1 text-[11px] font-semibold text-slate-800 shadow-sm hover:bg-white dark:border-white/10 dark:bg-white/10 dark:text-white"
        >
          {buttonLabel(row)}
        </button>
      ))}
    </div>
  );
}
