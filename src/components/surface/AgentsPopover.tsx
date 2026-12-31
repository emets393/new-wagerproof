import { useState, type ReactNode } from 'react';
import { ChevronRight } from 'lucide-react';
import { Link } from 'react-router-dom';
import { AgentHead } from '@/components/agents/AgentHead';
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover';
import type { AgentStance, FeedPick } from '@/features/picks/buildPicks';
import { boardLineText, shortTitle } from '@/features/picks/format';
import { getPrimaryColor } from '@/utils/agentColors';
import { TeamPair } from './TeamPair';

const minus = (text: string) => text.replace(/-(?=[\d.])/g, '−');

function history({ agent }: AgentStance): string | null {
  const decided = (agent.wins ?? 0) + (agent.losses ?? 0) + (agent.pushes ?? 0);
  if (!decided) return null;
  const units = agent.netUnits ?? 0;
  return `${agent.wins}–${agent.losses}${agent.pushes ? `–${agent.pushes}` : ''} · ${units >= 0 ? '+' : '−'}${Math.abs(units).toFixed(1)}u`;
}

function Analysis({ row, moved }: { row: AgentStance; moved: boolean }) {
  const { agent } = row;
  const record = history(row);
  return (
    <article className="wps-say">
      <AgentHead agentId={agent.id} spriteIndex={agent.spriteIndex} color={agent.color} size={34} pose="gaze" />
      <div>
        <Link to={`/agents?selected=${encodeURIComponent(agent.id)}`} className="wps-say-name">
          <strong>{agent.name}</strong>{!agent.owned && <small>Following</small>}<ChevronRight size={14} aria-hidden />
        </Link>
        <div className="wps-speech" style={{ '--agent': getPrimaryColor(agent.color ?? '#64748b') } as React.CSSProperties}>
          <small className="wps-num">
            {[record, row.confidence ? `${row.confidence}/5 confidence` : null].filter(Boolean).join(' · ') || 'No graded picks yet'}
          </small>
          {moved && <b className="wps-amber">Took {minus(row.selection)}{row.odds ? ` at ${minus(row.odds)}` : ''}</b>}
          <p>{row.reasoning.trim() || 'No written reasoning on this ticket.'}</p>
        </div>
      </div>
    </article>
  );
}

/** Who is on a pick and why. Agents at another number are listed apart, never counted as agreeing. */
export function AgentsPopover({ pick, children, label }: { pick: FeedPick; children: ReactNode; label: string }) {
  const [open, setOpen] = useState(false);
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger asChild><button type="button" className="wps-faces" aria-label={label}>{children}</button></PopoverTrigger>
      <PopoverContent align="end" collisionPadding={12} className="wps-menu wps-consensus">
        <header>
          <TeamPair teams={pick} />
          <div>
            <strong className="wps-h3">{shortTitle(pick)}</strong>
            <p className="wps-dim wps-small">
              {pick.boardLine !== null
                ? <span className="wps-amber">The line has moved to {boardLineText(pick)}</span>
                : pick.read ? <><span className="wps-green">{pick.read.lead}</span> {pick.read.detail}</> : pick.marketLabel}
            </p>
          </div>
        </header>
        {pick.agents.map((row) => <Analysis key={row.ticketId} row={row} moved={false} />)}
        {pick.moved.length > 0 && <h4 className="wps-inset-head">Same side, different number</h4>}
        {pick.moved.map((row) => <Analysis key={row.ticketId} row={row} moved />)}
      </PopoverContent>
    </Popover>
  );
}
