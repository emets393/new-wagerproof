import { Undo2 } from 'lucide-react';
import type { Watchlist } from './useWatchlist';

/** Stays after the toast fades, so an accidental remove is still recoverable. */
export function UndoButton({ watchlist }: { watchlist: Watchlist }) {
  if (!watchlist.undoState) return null;
  return (
    <div className="wps-note">
      <span>{watchlist.undoState.label}</span>
      <button type="button" className="wps-link inline-flex items-center gap-1.5" onClick={watchlist.undo}><Undo2 size={15} aria-hidden /> Undo</button>
    </div>
  );
}
