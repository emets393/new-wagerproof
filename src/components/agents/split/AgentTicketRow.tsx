import { Layers } from 'lucide-react';
import { MarketMark } from '@/components/surface/MarketMark';
import { TeamPair } from '@/components/surface/TeamPair';
import type { AgentHistoryItem } from './AgentPicksSection';
import { oddsText, signedUnits, ticketView, unitsText, type TicketView } from './ticketFormat';

export function TicketArt({ view, accent, scale = 1 }: { view: Pick<TicketView, 'teams'>; accent: string; scale?: number }) {
  if (view.teams) return <TeamPair teams={view.teams} scale={scale} />;
  return <span className="wps-stack" style={{ color: accent, width: 43 * scale, height: 43 * scale }} aria-hidden><Layers size={20 * scale} /></span>;
}

export function TicketResult({ view }: { view: TicketView }) {
  if (view.net === null) return <span className="wps-dim">{unitsText(view.units)}</span>;
  if (view.result === 'push') return <span className="wps-dim">Push</span>;
  return view.result === 'won'
    ? <span className="wps-green">Won · {signedUnits(view.net)}</span>
    : <span className="wps-red">Lost · {signedUnits(view.net)}</span>;
}

/** One of an agent's tickets as a flat row: what it took, why, and how it settled. `brief` leaves the why to the pane beside it. */
export function AgentTicketRow({ item, accent, brief, onOpen }: { item: AgentHistoryItem; accent: string; brief?: boolean; onOpen: () => void }) {
  const view = ticketView(item);
  const reason = view.net === null ? view.reasoning : view.actual;
  return (
    <button type="button" className="wps-ticket" onClick={onOpen}>
      <TicketArt view={view} accent={accent} />
      <span style={{ minWidth: 0 }}>
        <span className="wps-title">{view.mark && <MarketMark kind={view.mark} />}<span>{view.title}</span></span>
        <span className="wps-meta">{view.detail}</span>
      </span>
      <span className="wps-ticket-side">
        <span className="wps-odds">{oddsText(view.odds) ?? '—'}</span>
        <span className="wps-num wps-small"><TicketResult view={view} /></span>
      </span>
      {reason && !brief && (
        <span className="wps-why">
          <b>{view.net === null ? `Why ${view.confidence ? `${view.confidence}/5` : 'this pick'}` : 'Result'}</b> {reason}
        </span>
      )}
    </button>
  );
}
