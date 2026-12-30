/**
 * Betslip handoff buttons. Reads public.betslip_links_live on the CFB project.
 * Does not call The Odds API and does not write editors_picks.betslip_links.
 */

import { BetslipButtons } from '@/features/betslip/BetslipButtons';
import { editorTarget, hidesBetslipButton, marketFromBetType, selectionFromPick } from '@/features/betslip/match';
import type { BetslipSelection } from '@/features/betslip/types';

interface SportsbookButtonsProps {
  pickId?: string;
  gameId?: string;
  gameType: 'nfl' | 'cfb' | 'nba' | 'ncaab' | 'mlb' | string;
  awayTeam?: string;
  homeTeam?: string;
  selectedBetType?: string;
  betType?: string;
  pickSelection?: string;
  period?: string | null;
  player?: string | null;
  propMarket?: string | null;
  market?: string;
  selection?: BetslipSelection;
  compact?: boolean;
}

export function SportsbookButtons({
  gameId,
  gameType,
  awayTeam,
  homeTeam,
  selectedBetType,
  betType,
  pickSelection,
  period,
  player,
  propMarket,
  market,
  selection,
  compact = false,
}: SportsbookButtonsProps) {
  if (!gameId) return null;
  if (hidesBetslipButton({ betType: betType || selectedBetType, period, selection: pickSelection })) {
    return null;
  }

  let resolvedMarket = market;
  let resolvedSelection = selection;
  let resolvedPlayer = player || undefined;

  if ((!resolvedMarket || !resolvedSelection) && selectedBetType) {
    const editor = editorTarget({ sport: gameType, gameId, selectedBetType });
    if (!editor) return null;
    resolvedMarket = editor.market;
    resolvedSelection = editor.selection;
  }

  if ((!resolvedMarket || !resolvedSelection) && betType && pickSelection) {
    if (betType === 'prop') {
      if (!player || !propMarket) return null;
      const side = selectionFromPick({ betType: 'prop', selection: pickSelection });
      if (!side) return null;
      resolvedMarket = propMarket;
      resolvedSelection = side;
      resolvedPlayer = player;
    } else {
      const mapped = marketFromBetType(betType);
      const side = selectionFromPick({
        betType,
        selection: pickSelection,
        homeTeam,
        awayTeam,
      });
      if (!mapped || !side) return null;
      resolvedMarket = mapped;
      resolvedSelection = side;
    }
  }

  if (!resolvedMarket || !resolvedSelection) return null;

  return (
    <BetslipButtons
      sport={gameType}
      gameId={gameId}
      market={resolvedMarket}
      selection={resolvedSelection}
      player={resolvedPlayer}
      label={pickSelection}
      betType={betType}
      period={period}
      compact={compact}
    />
  );
}
