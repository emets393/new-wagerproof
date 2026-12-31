import { useEffect, useMemo, useRef, useState } from 'react';
import { ChevronDown, ChevronLeft, ChevronRight, Share, Star, X } from 'lucide-react';
import { Link } from 'react-router-dom';
import { toast } from 'sonner';
import { MarketMark } from '@/components/surface/MarketMark';
import { ticketBet, type FeedPick } from '@/features/picks/buildPicks';
import { boardLineText } from '@/features/picks/format';
import { SaveButton, SaveTicketButton } from '@/features/watchlist/SaveButton';
import { betTitle, gameKey } from '@/features/watchlist/bet';
import { sameGameTicket } from '@/features/watchlist/ticket';
import { cn } from '@/lib/utils';
import { AgentHead } from '../AgentHead';
import { AgentPickAuditPanel } from '../AgentPickAuditPanel';
import type { AgentHistoryItem } from './AgentPicksSection';
import { TicketArt } from './AgentTicketRow';
import { pickReasons, shareText } from './pickReasons';
import { oddsText, signedUnits, ticketMark, ticketTeams, ticketTitle, ticketView, unitsText } from './ticketFormat';

const RESULTS: Record<string, string> = { won: 'Won', lost: 'Lost', push: 'Push', pending: 'Open' };
const ROLES = { supports: 'Supports', caution: 'Caution', context: null };

export const historyId = (item: AgentHistoryItem) => (item.kind === 'pick' ? item.pick.id : item.parlay.id);

function Stars({ confidence }: { confidence: number }) {
  return (
    <span className="wps-stars" role="img" aria-label={`${confidence} out of 5`}>
      {[1, 2, 3, 4, 5].map((star) => <Star key={star} size={13} fill="currentColor" strokeWidth={0} className={star <= confidence ? 'is-on' : undefined} />)}
    </span>
  );
}

interface TicketDetailPaneProps {
  item: AgentHistoryItem;
  /** The tickets this one was opened with, in list order. */
  deck: AgentHistoryItem[];
  accent: string;
  agent: { id: string; name: string; sprite_index: number | null; avatar_color: string; is_public: boolean };
  /** The Picks row on this ticket's game, when it is still listed. */
  pick: FeedPick | null;
  onOpen: (id: string) => void;
  onClose: () => void;
}

/** One ticket in full, as the native drawer shows it: page sideways through the rest of the deck. */
export function TicketDetailPane({ item, deck, accent, agent, pick, onOpen, onClose }: TicketDetailPaneProps) {
  const [showAudit, setShowAudit] = useState(false);
  const [openReason, setOpenReason] = useState<number | null>(null);
  const [fullText, setFullText] = useState(false);
  const root = useRef<HTMLElement>(null);
  const start = useRef<{ x: number; y: number } | null>(null);
  const view = ticketView(item);
  const reasons = useMemo(() => pickReasons(item), [item]);
  const index = Math.max(0, deck.findIndex((entry) => historyId(entry) === historyId(item)));
  const go = (step: number) => { const next = deck[index + step]; if (next) onOpen(historyId(next)); };

  useEffect(() => { setShowAudit(false); setOpenReason(null); setFullText(false); root.current?.closest('.wps-scroll')?.scrollTo?.({ top: 0 }); }, [view.id]);
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.target instanceof HTMLElement && event.target.closest('input, textarea, [role="dialog"], [role="menu"]')) return;
      if (event.key === 'ArrowLeft') go(-1);
      if (event.key === 'ArrowRight') go(1);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  // Only an open parlay on one game can be saved as one ticket. A cross-game one has no shared research page.
  const sameGame = item.kind === 'parlay' && view.net === null && item.parlay.legs.length > 1
    && new Set(item.parlay.legs.map((leg) => `${leg.sport}:${leg.game_id}`)).size === 1;
  const sameGameLegs = useMemo(() => {
    if (!sameGame || item.kind !== 'parlay') return null;
    const bets = item.parlay.legs.map((leg) => ticketBet({
      id: leg.id, agent: { id: agent.id, name: agent.name, color: null, spriteIndex: null, owned: false },
      sport: String(leg.sport).toLowerCase(), gameId: String(leg.game_id), matchup: leg.matchup, gameDate: leg.game_date, betType: leg.bet_type,
      period: leg.period ?? null, selection: leg.pick_selection, odds: leg.odds, reasoning: '', confidence: null,
      player: leg.prop_player ?? null, playerMarket: leg.prop_market ?? null,
    }));
    // The leg only names its teams. The slate row carries the start time and codes a saved ticket needs.
    const slate = pick && {
      gameDate: pick.gameDate, startsAt: pick.startsAt, timeLabel: pick.timeLabel, awayTeam: pick.awayTeam, homeTeam: pick.homeTeam,
      awayAbbr: pick.awayAbbr, homeAbbr: pick.homeAbbr, awayLogo: pick.awayLogo, homeLogo: pick.homeLogo,
    };
    return bets.every((bet): bet is FeedPick => bet !== null)
      ? bets.map((bet) => (pick && gameKey(pick) === gameKey(bet) ? { ...bet, ...slate, title: betTitle({ ...bet, ...slate }) } : bet)) : null;
  }, [sameGame, item, agent.id, agent.name, pick]);
  const canSaveTicket = sameGameLegs !== null && sameGameTicket(sameGameLegs) !== null;

  const share = async () => {
    const url = `${window.location.origin}/agents?selected=${agent.id}&ticket=${view.id}`;
    const text = shareText(agent.name, view.title, oddsText(view.odds), item);
    try {
      if (navigator.share) await navigator.share({ text, url });
      else { await navigator.clipboard.writeText(`${text}\n${url}`); toast.success('Ticket link copied'); }
    } catch (error) {
      if ((error as Error).name !== 'AbortError') toast.error('Couldn’t share this ticket');
    }
  };

  const header = (
    <div className="wps-drawer-head">
      <AgentHead agentId={agent.id} spriteIndex={agent.sprite_index} color={agent.avatar_color} size={38} />
      <div><strong>{agent.name}</strong><small className="wps-num">Ticket {index + 1} of {Math.max(deck.length, 1)}</small></div>
      <span className="wps-cluster">
        {deck.length > 1 && (
          <>
            <button type="button" className="wps-round wps-page-arrow" aria-label="Previous ticket" disabled={index === 0} onClick={() => go(-1)}><ChevronLeft size={19} /></button>
            <button type="button" className="wps-round wps-page-arrow" aria-label="Next ticket" disabled={index === deck.length - 1} onClick={() => go(1)}><ChevronRight size={19} /></button>
          </>
        )}
        {agent.is_public && <button type="button" className="wps-round" aria-label="Share ticket" onClick={() => void share()}><Share size={17} /></button>}
        <button type="button" className="wps-round" aria-label="Close ticket" onClick={onClose}><X size={19} /></button>
      </span>
      {deck.length > 1 && <i className="wps-drawer-progress" aria-hidden><b style={{ width: `${((index + 1) / deck.length) * 100}%` }} /></i>}
    </div>
  );
  if (showAudit && item.kind === 'pick') return <>{header}<div className="wps-column"><AgentPickAuditPanel pick={item.pick} onBack={() => setShowAudit(false)} /></div></>;

  const tone = view.result === 'won' ? 'wps-green' : view.result === 'lost' ? 'wps-red' : undefined;
  const long = view.reasoning.length > 260;
  const line = pick && (pick.boardLine !== null || pick.moved.some((row) => row.ticketId === view.id));
  return (
    <article
      ref={root}
      aria-label={view.title}
      style={{ '--tint': accent, touchAction: 'pan-y' } as React.CSSProperties}
      onPointerDown={(event) => { start.current = event.pointerType === 'mouse' ? null : { x: event.clientX, y: event.clientY }; }}
      onPointerUp={(event) => {
        if (!start.current) return;
        const [dx, dy] = [event.clientX - start.current.x, event.clientY - start.current.y];
        start.current = null;
        if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(dy) * 1.8) go(dx < 0 ? 1 : -1);
      }}
      onPointerCancel={() => { start.current = null; }}
    >
      {header}
      <div className="wps-column" key={view.id}>
        <div className="wps-hero wps-page-in">
          <TicketArt view={view} accent={accent} scale={2} />
          <h2 className="wps-name">{view.mark && <MarketMark kind={view.mark} />}{view.title}</h2>
          <p className="wps-dim">{view.detail} · {new Date(`${view.date}T12:00:00`).toLocaleDateString('en-US', { month: 'short', day: 'numeric' })}</p>
          {line && pick && <p className="wps-amber wps-small">The line has moved{pick.boardLine !== null ? ` to ${boardLineText(pick)}` : ''}</p>}
          <dl className="wps-stats">
            <div><dt>Odds</dt><dd>{oddsText(view.odds) ?? '—'}</dd></div>
            <div><dt>{view.net === null ? 'Units' : 'Net units'}</dt><dd className={tone}>{view.net === null ? unitsText(view.units) : signedUnits(view.net)}</dd></div>
            <div><dt>Confidence</dt><dd>{view.confidence ? <Stars confidence={view.confidence} /> : '—'}</dd></div>
            <div><dt>Status</dt><dd className={tone}>{RESULTS[view.result] ?? view.result}</dd></div>
          </dl>
          {pick && view.net === null && (
            <div className="wps-actions">
              {/* A parlay's own Save must take the whole ticket, never the one leg the feed matched. */}
              {item.kind === 'parlay' ? sameGameLegs && <SaveTicketButton legs={sameGameLegs} /> : pick.savable && <SaveButton bet={pick} />}
              <Link className="wps-btn" to={`/picks?pick=${encodeURIComponent(pick.id)}`}>{pick.player ? 'Player research' : 'Game research'}<ChevronRight size={16} /></Link>
            </div>
          )}
        </div>
        {view.actual && <section className="wps-block"><h3 className="wps-h2">Result</h3><p>{view.actual}</p></section>}
        {item.kind === 'parlay' && (
          <section className="wps-block">
            <h3 className="wps-h2">Legs</h3>
            {item.parlay.legs.map((leg) => {
              const teams = ticketTeams(leg.sport, leg.matchup);
              return (
                <div key={leg.id} className="wps-agent">
                  <TicketArt view={{ teams }} accent={accent} />
                  <span style={{ flex: 1, minWidth: 0 }}>
                    <span className="wps-title"><MarketMark kind={ticketMark(leg.bet_type, leg.pick_selection)} /><span>{ticketTitle(leg.pick_selection, teams, leg.prop_player)}</span></span>
                    <span className="wps-meta">{teams.awayAbbr} @ {teams.homeAbbr} · {RESULTS[leg.leg_result] ?? leg.leg_result}</span>
                  </span>
                  <span className="wps-odds">{oddsText(leg.odds) ?? ''}</span>
                </div>
              );
            })}
            {sameGame && !canSaveTicket && <p className="wps-dim wps-small">This ticket can’t be saved to the Watchlist, because a leg’s line, price or start time isn’t clear.</p>}
          </section>
        )}
        <section className="wps-block">
          <h3 className="wps-why-head"><AgentHead agentId={agent.id} spriteIndex={agent.sprite_index} color={agent.avatar_color} size={28} />Why {agent.name} picked it</h3>
          {view.reasoning
            ? <p className={cn('wps-reasoning', long && !fullText && 'is-clamped')}>{view.reasoning}</p>
            : reasons.length === 0 && <p className="wps-dim">No reasons were saved with this pick.</p>}
          {long && <button type="button" className="wps-link wps-small" aria-expanded={fullText} onClick={() => setFullText(!fullText)}>{fullText ? 'Show less' : 'Read full explanation'}</button>}
          {reasons.length > 0 && (
            <div className="wps-factors">
              {reasons.map((reason, row) => {
                const opened = openReason === row;
                const body = (
                  <>
                    <i aria-hidden />
                    <span><strong>{reason.title}</strong>{(ROLES[reason.role] || reason.note) && <small>{ROLES[reason.role] && <em>{ROLES[reason.role]}</em>}{ROLES[reason.role] && reason.note && ' · '}{reason.note}</small>}</span>
                    {reason.value && <b className="wps-num">{reason.value}</b>}
                    {reason.detail && <ChevronDown size={16} className="wps-dim" style={{ transform: opened ? 'rotate(180deg)' : undefined }} aria-hidden />}
                  </>
                );
                return (
                  <div key={`${view.id}-${row}`} data-role={reason.role}>
                    {reason.detail
                      ? <button type="button" aria-expanded={opened} onClick={() => setOpenReason(opened ? null : row)}>{body}</button>
                      : <div className="wps-factor">{body}</div>}
                    {opened && <p>{reason.detail}</p>}
                  </div>
                );
              })}
            </div>
          )}
        </section>
        {item.kind === 'pick' && item.pick.ai_audit_payload && (
          <section className="wps-block"><button type="button" className="wps-link" onClick={() => setShowAudit(true)}>See the data behind this pick</button></section>
        )}
      </div>
    </article>
  );
}
