import type { ReactNode } from 'react';
import { Settings, Zap } from 'lucide-react';
import { Link } from 'react-router-dom';
import { SidebarTrigger, useSidebar } from '@/components/ui/sidebar';
import { useWatchlist } from '@/features/watchlist/useWatchlist';
import './surface.css';

/** Screen title with the Watchlist bolt. Desktop is one row: the sidebar already carries the wordmark and Settings. */
export function SurfaceHeader({ title, children }: { title: string; children?: ReactNode }) {
  const { isMobile, toggleSidebar } = useSidebar();
  const count = useWatchlist().upcoming.length;
  const saved = (
    <Link to="/watchlist" className="wps-green" aria-label={`Watchlist, ${count} saved`}>
      <Zap size={20} fill="currentColor" strokeWidth={0} aria-hidden />{count > 0 && count}
    </Link>
  );
  if (!isMobile) {
    return (
      <div className="wps-top is-desk">
        <SidebarTrigger className="size-8" title="Toggle sidebar" />
        <h1>{title}</h1>
        <span className="wps-capsule">{saved}{children}</span>
      </div>
    );
  }
  return (
    <>
      <div className="wps-top">
        <span className="wps-brand"><span>Wager<b>Proof</b></span></span>
        <span className="wps-capsule">
          {saved}
          {children}
          {/* Phones have no visible sidebar, so the gear opens it: that is where every other page and setting lives. */}
          <button type="button" aria-label="Menu and settings" onClick={toggleSidebar}><Settings size={21} /></button>
        </span>
      </div>
      <h1>{title}</h1>
    </>
  );
}
