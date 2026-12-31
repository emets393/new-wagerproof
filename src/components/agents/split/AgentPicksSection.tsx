import { trackEvent } from '@/lib/mixpanel';
import * as React from 'react';
import { teamAbbr } from '@/utils/teamAbbr';
import { parseMatchup, PickRouteRow } from '../AgentPickCard';
import { AgentTicketShell, resolveTicketLogo, TICKET_STATUS, TicketSportIcon, teamColorPair } from '../AgentTicketShell';
import { AgentParlay, AgentPick, PickResult } from '@/types/agent';

// History mixes straight picks (avatar_picks) and parlay tickets
// (avatar_parlays) — parlay agents write ONLY to the latter, so without this
// merge their history renders empty.
export type AgentHistoryItem =
  | { kind: 'pick'; date: string; createdAt: string; pick: AgentPick }
  | { kind: 'parlay'; date: string; createdAt: string; parlay: AgentParlay };

type HistoryItem = AgentHistoryItem;

const RESULT_STYLE: Record<PickResult, string> = {
  won: 'bg-emerald-500/15 text-emerald-500',
  lost: 'bg-red-500/15 text-red-500',
  push: 'bg-amber-500/15 text-amber-500',
  pending: 'bg-slate-500/15 text-slate-400',
};

export const TicketRelationship = React.createContext('unknown');

export function recordTicket(item: AgentHistoryItem, relationship: string) {
  const ticket = item.kind === 'pick' ? item.pick : item.parlay;
  const fields = { relationship, source: 'agent', agent_id: ticket.avatar_id, result: ticket.result };
  if (item.kind === 'pick') trackEvent('Pick Opened', {
    ...fields, pick_id: ticket.id, run_id: item.pick.ai_audit_payload?.run_id, sport: item.pick.sport, market: item.pick.bet_type,
  });
  else trackEvent('Parlay Opened', { ...fields, parlay_id: ticket.id });
  if (ticket.result !== 'pending') trackEvent('Pick Result Viewed', { ...fields, ticket_id: ticket.id });
}

export function MiniHistoryTicket({ item, accent, selected, onSelect }: { item: HistoryItem; accent?: string; selected: boolean; onSelect: () => void }) {
  const relationship = React.useContext(TicketRelationship);
  const isPick = item.kind === 'pick';
  const sport = isPick ? item.pick.sport : item.parlay.sport;
  const result = isPick ? item.pick.result : item.parlay.result;
  const selection = isPick ? item.pick.pick_selection : `${item.parlay.legs_count}-leg parlay`;
  const matchup = isPick ? item.pick.matchup : item.parlay.legs.map((leg) => leg.matchup).slice(0, 2).join(' · ');
  const market = isPick ? item.pick.bet_type.replace('_', ' ') : 'parlay';
  const odds = isPick ? item.pick.odds : item.parlay.combined_odds;
  const units = isPick ? item.pick.units : item.parlay.units;
  const reasoning = isPick ? item.pick.reasoning_text : item.parlay.reasoning_text;

  if (isPick) {
    const { away, home } = parseMatchup(item.pick.matchup);
    const awayAbbr = teamAbbr(away, item.pick.sport);
    const homeAbbr = teamAbbr(home, item.pick.sport);
    const awayColors = teamColorPair(away, item.pick.sport, awayAbbr);
    const homeColors = teamColorPair(home, item.pick.sport, homeAbbr);
    const status = TICKET_STATUS[item.pick.result];
    return (
      <div className={`h-[264px] w-[178px] shrink-0 snap-start rounded-[18px] transition duration-200 hover:-translate-y-1 ${selected ? 'z-10 ring-2 ring-inset' : ''}`} style={{ '--tw-ring-color': accent } as React.CSSProperties}>
        <AgentTicketShell tear={116} interactive onClick={() => { recordTicket(item, relationship); onSelect(); }} className="h-[264px] w-[178px] overflow-hidden rounded-[18px] shadow-[0_10px_24px_rgba(50,42,28,0.16)] dark:shadow-[0_10px_20px_rgba(0,0,0,0.45)]">
          <TicketSportIcon sport={item.pick.sport} className="pointer-events-none absolute -right-6 -top-5 h-[92px] w-[92px] text-slate-900 opacity-[0.04] dark:text-white dark:opacity-[0.055]" />
          <div className="flex h-[116px] flex-col px-[14px] pt-3">
            <div className="flex items-center gap-1.5">
              <span className="text-[10px] font-extrabold uppercase tracking-[0.06em] text-slate-500 dark:text-white/55">{item.pick.sport}</span>
              <span className="ml-auto">
                {item.pick.result === 'pending' ? (
                  <span className="text-[10px] font-bold" style={{ color: accent }}>{item.pick.confidence}/5</span>
                ) : (
                  <span className="rounded-full px-[7px] py-[3px] text-[9px] font-black tracking-[0.05em]" style={{ color: status.color, background: `${status.color}29` }}>{status.text}</span>
                )}
              </span>
            </div>
            <div className="my-auto">
              <PickRouteRow awayAbbr={awayAbbr} homeAbbr={homeAbbr} awayColors={awayColors} homeColors={homeColors} awayLogo={resolveTicketLogo(away, item.pick.sport, awayAbbr)} homeLogo={resolveTicketLogo(home, item.pick.sport, homeAbbr)} sport={item.pick.sport} dotColor={item.pick.result === 'pending' ? 'rgba(255,255,255,.4)' : status.color} />
            </div>
          </div>
          <div className="flex h-[148px] flex-col overflow-hidden px-[14px] pb-[14px] pt-[11px]">
            <p className="line-clamp-2 h-[34px] shrink-0 text-[15px] font-black leading-[17px] text-slate-950 dark:text-white">{item.pick.pick_selection}</p>
            <div className="mt-[7px] flex h-[27px] shrink-0 items-start justify-between gap-1">
              <span className="min-w-0"><small className="block text-[9px] font-medium text-slate-500 dark:text-white/45">Market</small><b className="block max-w-[54px] truncate text-[11px] font-semibold capitalize text-slate-900 dark:text-white">{market}</b></span>
              <span className="text-center"><small className="block text-[9px] font-medium text-slate-500 dark:text-white/45">Odds</small><b className="font-mono text-[13px] font-semibold text-slate-900 dark:text-white">{odds || '—'}</b></span>
              <span className="text-right"><small className="block text-[9px] font-medium text-slate-500 dark:text-white/45">Units</small><b className="font-mono text-[13px] font-semibold" style={{ color: accent }}>{units}u</b></span>
            </div>
            {reasoning && (
              <div className="mt-[7px] min-h-0 flex-1 overflow-hidden border-t border-stone-300 dark:border-white/[0.07] pt-[5px]">
                <p className="line-clamp-3 text-[10px] leading-[13px] text-slate-500 dark:text-white/50">{reasoning}</p>
              </div>
            )}
          </div>
        </AgentTicketShell>
      </div>
    );
  }

  return (
    <button
      type="button"
      onClick={() => { recordTicket(item, relationship); onSelect(); }}
      aria-pressed={selected}
      className={`group relative h-[264px] w-[178px] shrink-0 snap-start overflow-hidden rounded-[18px] border border-stone-300/80 bg-gradient-to-b from-[#fffdf8] to-[#f3efe5] text-left text-slate-950 shadow-[0_10px_24px_rgba(50,42,28,0.16)] transition duration-200 hover:-translate-y-1 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset dark:border-white/[0.07] dark:from-[#141927] dark:to-[#0D101A] dark:text-white dark:shadow-[0_10px_20px_rgba(0,0,0,0.45)] ${selected ? 'z-10 ring-2 ring-inset' : ''}`}
      style={{ borderColor: selected ? accent : undefined, '--tw-ring-color': accent } as React.CSSProperties}
    >
      <span aria-hidden className="pointer-events-none absolute -right-5 -top-4 text-[82px] font-black leading-none text-slate-900 opacity-[0.035] dark:text-white dark:opacity-[0.045]">↗</span>
      <div className="flex h-[116px] flex-col px-[14px] pt-3">
        <div className="flex items-center gap-2">
          <span className="text-[10px] font-extrabold uppercase tracking-[0.06em]" style={{ color: accent }}>↗ PARLAY</span>
          <span className="ml-auto" />
          <span className={`rounded-full px-1.5 py-0.5 text-[9px] font-black uppercase tracking-wide ${RESULT_STYLE[result]}`}>{result}</span>
        </div>
        <div className="mt-2 space-y-1 overflow-hidden">
          {item.parlay.legs.slice(0, 4).map((leg) => (
            <div key={leg.id} className="flex min-w-0 items-center gap-[5px]">
              <span className={`h-1 w-1 shrink-0 rounded-full ${leg.leg_result === 'won' ? 'bg-emerald-500' : leg.leg_result === 'lost' ? 'bg-red-500' : leg.leg_result === 'push' ? 'bg-amber-500' : 'bg-white/35'}`} />
              <span className="truncate text-[11px] font-semibold leading-[14px] text-slate-900 dark:text-white">{leg.pick_selection}</span>
            </div>
          ))}
        </div>
      </div>
      <div className="relative flex h-[148px] flex-col overflow-hidden border-t border-dashed border-stone-400/50 px-[14px] pb-[14px] pt-[11px] dark:border-white/15">
        <span className="absolute -left-2 -top-2 h-4 w-4 rounded-full bg-[hsl(var(--widget-card-bg,var(--background)))]" />
        <span className="absolute -right-2 -top-2 h-4 w-4 rounded-full bg-[hsl(var(--widget-card-bg,var(--background)))]" />
        <p className="h-[18px] shrink-0 truncate text-[15px] font-black leading-[18px] text-slate-950 dark:text-white">{item.parlay.legs_count}-Leg Ticket</p>
        <div className="mt-[7px] grid h-[27px] shrink-0 grid-cols-3 gap-1">
          <span><small className="block text-[9px] text-slate-500 dark:text-white/45">Legs</small><b className="block truncate text-[11px]">{item.parlay.legs_count}</b></span>
          <span className="text-center"><small className="block text-[9px] text-slate-500 dark:text-white/45">Odds</small><b className="font-mono text-[13px]">{odds || '—'}</b></span>
          <span className="text-right"><small className="block text-[9px] text-slate-500 dark:text-white/45">Units</small><b className="font-mono text-[13px]" style={{ color: accent }}>{units}u</b></span>
        </div>
        {reasoning && (
          <div className="mt-[7px] min-h-0 flex-1 overflow-hidden border-t border-stone-300 pt-[5px] dark:border-white/[0.07]">
            <p className="line-clamp-3 text-[10px] leading-[13px] text-slate-500 dark:text-white/50">{reasoning}</p>
          </div>
        )}
      </div>
    </button>
  );
}
