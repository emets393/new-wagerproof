import * as React from 'react';
import { ChevronLeft } from 'lucide-react';
import {
  ResizablePanelGroup,
  ResizablePanel,
  ResizableHandle,
} from '@/components/ui/resizable';
import { cn } from '@/lib/utils';
import '@/components/surface/surface.css';

const DESKTOP_BREAKPOINT = 1024;

/** True at ≥1024px — the split view collapses to a single column below this. */
export function useIsDesktopSplit() {
  const [isDesktop, setIsDesktop] = React.useState<boolean>(
    () => typeof window !== 'undefined' && window.innerWidth >= DESKTOP_BREAKPOINT
  );

  React.useEffect(() => {
    const mql = window.matchMedia(`(min-width: ${DESKTOP_BREAKPOINT}px)`);
    const onChange = () => setIsDesktop(mql.matches);
    mql.addEventListener('change', onChange);
    onChange();
    return () => mql.removeEventListener('change', onChange);
  }, []);

  return isDesktop;
}

interface SplitViewLayoutProps {
  list: React.ReactNode;
  detail: React.ReactNode;
  /** Mobile only: when true the detail replaces the list (iOS push). */
  showDetailOnMobile: boolean;
  onBackFromDetail: () => void;
  /** Title shown next to the mobile back button. */
  detailBackLabel?: string;
  /** Persists the user's panel-size drag per surface (localStorage key). */
  storageId?: string;
  /** Desktop sizing can be tuned when the master pane is itself a detail view. */
  listDefaultSize?: number;
  listMinSize?: number;
  listMaxSize?: number;
  className?: string;
}

/**
 * iOS-style master/detail shell. Desktop: resizable side-by-side panels, each
 * with its own scroll. Below 1024px: single column, detail swaps in with a
 * back bar. Parent must give this a bounded height (flex column with min-h-0).
 */
export function SplitViewLayout({
  list,
  detail,
  showDetailOnMobile,
  onBackFromDetail,
  detailBackLabel = 'Back',
  storageId = 'wagerproof-split-view',
  listDefaultSize = 32,
  listMinSize = 24,
  listMaxSize = 44,
  className,
}: SplitViewLayoutProps) {
  const isDesktop = useIsDesktopSplit();

  if (!isDesktop) {
    return (
      <div className={cn('relative h-full min-h-0', className)}>
        {/* Hidden, not unmounted, so Back returns to the same search and scroll position. */}
        <div className={cn('absolute inset-0 overflow-x-hidden overflow-y-auto', showDetailOnMobile && 'invisible')}>{list}</div>
        {showDetailOnMobile && (
          <div className="absolute inset-0 flex flex-col bg-background">
            <div className="wps shrink-0" style={{ height: 'auto' }}>
              <div className="wps-research-bar">
                <button type="button" className="wps-round" aria-label={`Back to ${detailBackLabel}`} onClick={onBackFromDetail}><ChevronLeft size={21} /></button>
                <span className="wps-h3">{detailBackLabel}</span>
              </div>
            </div>
            <div className="min-h-0 min-w-0 flex-1 overflow-x-hidden overflow-y-auto">{detail}</div>
          </div>
        )}
      </div>
    );
  }

  return (
    <ResizablePanelGroup
      direction="horizontal"
      autoSaveId={storageId}
      className={cn('h-full min-h-0', className)}
    >
      <ResizablePanel defaultSize={listDefaultSize} minSize={listMinSize} maxSize={listMaxSize}>
        <div className="h-full min-h-0 min-w-0 overflow-x-hidden overflow-y-auto">{list}</div>
      </ResizablePanel>
      <ResizableHandle className="bg-border/40 hover:bg-primary/40" />
      <ResizablePanel defaultSize={100 - listDefaultSize}>
        <div className="h-full min-h-0 min-w-0 overflow-x-hidden overflow-y-auto">{detail}</div>
      </ResizablePanel>
    </ResizablePanelGroup>
  );
}
