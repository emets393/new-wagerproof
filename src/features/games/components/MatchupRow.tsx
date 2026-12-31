import { Lock } from 'lucide-react';
import { TeamPair } from '@/components/surface/TeamPair';
import type { GameAgentConsensus } from '@/services/agentConsensusService';
import { cn } from '@/lib/utils';
import { useInViewOnce } from '../hooks/useInViewOnce';
import { formatMoneyline, formatSpread } from '../api/shared';
import type { GameFeedItem } from '../types';
import { AgentConsensusStrip } from './AgentConsensusStrip';
import { PolymarketSparkline } from './PolymarketSparkline';
import { ProjectionPills } from './ProjectionPills';

/** The native matchup row: each team's spread, moneyline and total in columns. Shared by /games and Picks. */
export function MatchupRow({ item, selected, locked, consensus, extra, onOpen }: {
  item: GameFeedItem;
  selected: boolean;
  locked: boolean;
  consensus?: GameAgentConsensus;
  extra?: React.ReactNode;
  onOpen: () => void;
}) {
  // Polymarket fetches per row, so a row waits until it is near the screen.
  const { ref, seen } = useInViewOnce<HTMLLIElement>();
  const { awayTeam: away, homeTeam: home, lines } = item;
  const teams = {
    sport: item.sport, awayTeam: away.name, homeTeam: home.name, awayAbbr: away.abbrev, homeAbbr: home.abbrev,
    awayLogo: away.logoUrl, homeLogo: home.logoUrl,
  };
  const total = lines.total ?? '–';
  const final = item.sport === 'mlb' ? (item.raw as { is_final_prediction?: boolean })?.is_final_prediction : undefined;
  return (
    <li ref={ref} className={cn('wps-matchup', selected && 'is-active', locked && 'is-locked')}>
      <button type="button" data-pick={`${item.sport}:${item.id.toLowerCase()}|game`} aria-current={selected || undefined} onClick={onOpen} aria-label={`${locked ? 'Unlock ' : ''}${away.name} at ${home.name}, ${item.gameTimeLabel}`}>
        <TeamPair teams={teams} />
        <span className="wps-lines" aria-hidden={locked || undefined}>
          <span /><small>Spread</small><small>ML</small><small>Total</small>
          <b>{away.abbrev}</b><span>{formatSpread(lines.awaySpread)}</span><span>{formatMoneyline(lines.awayML)}</span><span>O {total}</span>
          <b>{home.abbrev}</b><span>{formatSpread(lines.homeSpread)}</span><span>{formatMoneyline(lines.homeML)}</span><span>U {total}</span>
        </span>
        <span className="wps-matchup-side">
          <span className="wps-meta" style={{ margin: 0 }}>{item.status === 'postponed' ? 'Postponed' : item.gameTimeLabel}</span>
          {!locked && seen && (
            <PolymarketSparkline
              awayTeam={away.name} homeTeam={home.name} awayAbbrev={away.abbrev} homeAbbrev={home.abbrev}
              awayColor={away.colors.primary} homeColor={home.colors.primary} league={item.sport} width={84} height={34}
            />
          )}
        </span>
      </button>
      {!locked && (
        <div className="wps-matchup-foot">
          <ProjectionPills edges={item.edges} awayTeam={away} homeTeam={home} signalCount={item.signalCount} />
          {final !== undefined && <span className={cn('wps-chip', final ? 'is-won' : 'is-quiet')}>{final ? 'Final model' : 'Early model'}</span>}
          {extra}
          {consensus && <AgentConsensusStrip consensus={consensus} />}
        </div>
      )}
      {locked && <span className="wps-matchup-lock"><Lock size={14} aria-hidden /> Pro</span>}
    </li>
  );
}
