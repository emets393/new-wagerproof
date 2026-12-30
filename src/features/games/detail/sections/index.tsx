import type { GameAgentConsensus } from '@/services/agentConsensusService';
import type { GameFeedItem } from '../../types';
import { BetslipGameLines } from '@/features/betslip';
import { NflSections } from './nfl';
import { CfbSections } from './cfb';
import { NbaSections } from './nba';
import { NcaabSections } from './ncaab';
import { MlbSections } from './mlb';

export interface SportSectionsProps {
  game: GameFeedItem;
  extras: Record<string, unknown>;
  /** AI completion texts for this game, keyed by widget type. */
  completions: Record<string, string>;
  onCompletionGenerated: (gameId: string) => void;
  /** Kept for callers. Consensus leads the pane for every sport. */
  consensus?: GameAgentConsensus;
}

/**
 * Per-sport widget stacks for the detail pane, ported from GameDetailsModal,
 * MatchupOverviewModal, the CFB slate modal, and the MLB inline detail.
 */
export function SportSections(props: SportSectionsProps) {
  const stack = (() => {
    switch (props.game.sport) {
      case 'nfl':
        return <NflSections {...props} />;
      case 'cfb':
        return <CfbSections {...props} />;
      case 'nba':
        return <NbaSections {...props} />;
      case 'ncaab':
        return <NcaabSections {...props} />;
      case 'mlb':
        return <MlbSections {...props} />;
      default:
        return null;
    }
  })();
  if (!stack) return null;
  return (
    <>
      <BetslipGameLines game={props.game} />
      {stack}
    </>
  );
}
