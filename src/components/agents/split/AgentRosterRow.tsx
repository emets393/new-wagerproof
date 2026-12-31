import type { CSSProperties, ReactNode } from 'react';
import { Star } from 'lucide-react';
import { GradeStamp, SportCircles, Sparkline } from '@/components/surface/AgentBits';
import { MarketMark } from '@/components/surface/MarketMark';
import type { AgentTicket } from '@/features/picks/buildPicks';
import type { AgentRecordSet } from '@/hooks/useAgentRecords';
import { cn } from '@/lib/utils';
import type { Sport } from '@/types/agent';
import { getPrimaryColor } from '@/utils/agentColors';
import { recordWinRate } from '@/utils/agentRecords';
import { AgentAvatarTile } from './AgentAvatarTile';
import { TicketArt } from './AgentTicketRow';
import type { AgentStatus } from './agentStatus';
import { oddsText, ticketMark, ticketTeams, ticketTitle } from './ticketFormat';

export interface RosterAgent {
  id: string;
  name: string;
  color: string;
  spriteIndex?: number | null;
  sports: Sport[];
}

const RANK_COLORS = ['var(--wps-amber)', '#c0c0c0', '#cd7f32'];

export function RankLabel({ rank }: { rank: number }) {
  return <span className="wps-num" style={{ flex: 'none', fontSize: 15, fontWeight: 600, color: RANK_COLORS[rank - 1] ?? 'var(--wps-dim)' }}>#{rank}</span>;
}

/** The native roster row. Owned, followed and ranked agents differ only in what sits on the right. */
export function AgentRosterRow({ agent, selected, onSelect, record, records, streak = 0, status, rank, side, pinned, unread, asleep, menu }: {
  agent: RosterAgent;
  selected: boolean;
  onSelect: () => void;
  record: string;
  records?: AgentRecordSet;
  streak?: number;
  status?: AgentStatus;
  rank?: number;
  side?: ReactNode;
  pinned?: boolean;
  unread?: boolean;
  asleep?: boolean;
  menu?: ReactNode;
}) {
  const week = records?.[7];
  const rate = week ? recordWinRate(week) : null;
  return (
    <div className={cn('wps-agent-row', selected && 'is-active')}>
      <button type="button" className="wps-agent-main" aria-current={selected || undefined} onClick={onSelect}>
        <span className="wps-face">
          <AgentAvatarTile agentId={agent.id} spriteIndexOverride={agent.spriteIndex} color={agent.color} size={52} crown={rank} asleep={asleep} />
          {pinned && <span className="wps-pin" role="img" aria-label="Pinned"><Star size={9} fill="currentColor" strokeWidth={0} /></span>}
          {unread && <span className="wps-unread" role="img" aria-label="New picks" />}
        </span>
        <span style={{ minWidth: 0 }}>
          <span className="wps-agent-name">
            {rank !== undefined && <RankLabel rank={rank} />}
            <span>{agent.name}</span>
            <GradeStamp grade={records?.grade} />
          </span>
          <span className="wps-agent-meta"><SportCircles sports={agent.sports} /><span className="wps-num">{record}</span></span>
          {status && (
            <span className="wps-status" data-tone={status.tone}><i aria-hidden />{status.text}</span>
          )}
        </span>
        <span className="wps-agent-side wps-num">
          {side ?? (
            <>
              {streak !== 0 && <b className={streak > 0 ? 'wps-green' : 'wps-red'}>{streak > 0 ? `W${streak}` : `L${-streak}`}</b>}
              {week && rate !== null ? (
                <>
                  <span>L7D {Math.round(rate * 100)}%</span>
                  <Sparkline values={records!.form} wins={week.wins} losses={week.losses} />
                </>
              ) : records && <span>No grades in 7d</span>}
            </>
          )}
        </span>
      </button>
      {menu}
    </div>
  );
}

/** An agent's open tickets, paged sideways under its row. */
export function RosterTickets({ agent, tickets, tinted = false, onOpen }: { agent: RosterAgent; tickets: AgentTicket[]; tinted?: boolean; onOpen: (ticketId: string) => void }) {
  if (!tickets.length) return null;
  return (
    <div className="wps-pages" role="group" aria-label={`${agent.name}'s picks`}>
      {tickets.map((ticket) => {
        const teams = ticketTeams(ticket.sport, ticket.matchup);
        return (
          <button key={ticket.id} type="button" className={cn('wps-page-card', tinted && 'is-tinted')} style={{ '--agent': getPrimaryColor(agent.color) } as CSSProperties} onClick={() => onOpen(ticket.id)}>
            <TicketArt view={{ teams }} accent={agent.color} />
            <span style={{ minWidth: 0 }}>
              <span className="wps-title"><MarketMark kind={ticketMark(ticket.betType, ticket.selection)} /><span>{ticketTitle(ticket.selection, teams, ticket.player)}</span></span>
              <span className="wps-meta">{teams.awayAbbr} @ {teams.homeAbbr} · {ticket.sport.toUpperCase()}</span>
            </span>
            <span className="wps-odds">{oddsText(ticket.odds) ?? ''}</span>
            {ticket.reasoning && <span className="wps-why"><b>{ticket.confidence ? `Why ${ticket.confidence}/5` : 'Why'}</b> {ticket.reasoning}</span>}
          </button>
        );
      })}
    </div>
  );
}
