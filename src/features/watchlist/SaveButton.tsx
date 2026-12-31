import { Zap, ZapOff } from 'lucide-react';
import type { ReactNode } from 'react';
import { cn } from '@/lib/utils';
import { shortTitle } from '@/features/picks/format';
import { betId, hasStarted } from './bet';
import { sameGameTicket, TICKET_TITLE } from './ticket';
import { useWatchlist, type SavableBet } from './useWatchlist';

function useSave(bet: SavableBet) {
  const watchlist = useWatchlist();
  const id = betId(bet);
  const saved = watchlist.ids.has(id);
  const conflict = saved ? null : watchlist.conflictFor(bet);
  const label = saved
    ? `Remove ${shortTitle(bet)} from Watchlist`
    : conflict ? `Replace ${conflict.saved.title} with ${shortTitle(bet)}` : `Save ${shortTitle(bet)} to Watchlist`;
  const toggle = () => (saved ? watchlist.remove({ id, title: bet.title }) : watchlist.save(bet));
  return { saved, conflict, label, toggle };
}

/** The Watchlist bolt used on every screen that shows a bettable line. */
export function SaveBolt({ bet, className }: { bet: SavableBet; className?: string }) {
  const { saved, label, toggle } = useSave(bet);
  if (hasStarted(bet) && !saved) return null;
  return (
    <button
      type="button"
      className={cn('wps-bolt', saved && 'is-on', className)}
      aria-pressed={saved}
      aria-label={label}
      title={label}
      onClick={(event) => { event.stopPropagation(); toggle(); }}
    >
      {saved ? <Zap size={17} fill="currentColor" strokeWidth={0} /> : <Zap size={16} />}
    </button>
  );
}

/** The same action with words, for a detail screen's toolbar. */
export function SaveButton({ bet }: { bet: SavableBet }) {
  const { saved, conflict, label, toggle } = useSave(bet);
  if (hasStarted(bet) && !saved) return null;
  return (
    <button type="button" className={cn('wps-savepill', saved && 'is-on')} aria-pressed={saved} aria-label={label} onClick={toggle}>
      {saved ? <ZapOff size={15} /> : <Zap size={15} fill="currentColor" strokeWidth={0} />}
      {saved ? 'Saved' : conflict?.kind === 'opposite' ? 'Replace other side' : conflict ? 'Replace line' : 'Save'}
    </button>
  );
}

/** One line in an odds grid. The whole cell saves it. */
export function SaveCell({ bet, children }: { bet: SavableBet; children: ReactNode }) {
  const { saved, label, toggle } = useSave(bet);
  if (hasStarted(bet) && !saved) return <span className="wps-cell">{children}</span>;
  return (
    <button type="button" className={cn('wps-cell', saved && 'is-on')} aria-pressed={saved} aria-label={label} title={label} onClick={toggle}>
      {children}<Zap size={12} fill={saved ? 'currentColor' : 'none'} strokeWidth={saved ? 0 : 2} aria-hidden />
    </button>
  );
}

/** Saves every leg of one game as a single ticket, in one press. */
export function SaveTicketButton({ legs, book = null }: { legs: SavableBet[]; book?: string | null }) {
  const watchlist = useWatchlist();
  const ticket = sameGameTicket(legs, book);
  if (!ticket) return null;
  const saved = watchlist.ids.has(ticket.id);
  if (hasStarted(ticket) && !saved) return null;
  return (
    <button
      type="button"
      className={cn('wps-savepill', saved && 'is-on')}
      aria-pressed={saved}
      aria-label={saved ? `Remove ${TICKET_TITLE} from Watchlist` : `Save all ${legs.length} legs to Watchlist as one ticket`}
      onClick={() => (saved ? watchlist.remove(ticket) : watchlist.savePick(ticket))}
    >
      {saved ? <ZapOff size={15} /> : <Zap size={15} fill="currentColor" strokeWidth={0} />}
      {saved ? 'Ticket saved' : 'Save ticket'}
    </button>
  );
}
