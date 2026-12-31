import type { ReactNode } from 'react';
import { ArrowDownUp, Check, ChevronDown, Search, X } from 'lucide-react';
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from '@/components/ui/dropdown-menu';
import { cn } from '@/lib/utils';

export interface Choice { value: string; label: string }

function Choices({ options, value, onChange }: { options: Choice[]; value: string; onChange: (value: string) => void }) {
  return options.map((option) => (
    <DropdownMenuItem key={option.value} onSelect={() => onChange(option.value)} className="justify-between gap-4">
      {option.label}{option.value === value && <Check size={16} aria-label="Selected" />}
    </DropdownMenuItem>
  ));
}

/** A pill that opens a menu, like the "Picks ⌄" mode switch. */
export function MenuPill({ label, options, value, active = false, onChange }: {
  label: string; options: Choice[]; value: string; active?: boolean; onChange: (value: string) => void;
}) {
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <button type="button" className={cn('wps-pill', active && 'is-on')}>{label}<ChevronDown size={14} aria-hidden /></button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="start" className="wps-menu"><Choices options={options} value={value} onChange={onChange} /></DropdownMenuContent>
    </DropdownMenu>
  );
}

export function Pill({ on, all = false, onClick, children }: { on: boolean; all?: boolean; onClick: () => void; children: ReactNode }) {
  return (
    <button type="button" aria-pressed={on} className={cn('wps-pill', on && (all ? 'is-all' : 'is-on'))} onClick={onClick}>{children}</button>
  );
}

/** Active filters sit right after "All", so what is on is always in view. */
export function activeFirst<T extends { on: boolean }>(pills: T[]): T[] {
  return [...pills.filter((pill) => pill.on), ...pills.filter((pill) => !pill.on)];
}

/** The search field with sort inside it, above one scrolling row of pills. */
export function FeedControls({ query, onQuery, placeholder, onSort, sorted = false, children }: {
  query: string;
  onQuery: (value: string) => void;
  placeholder: string;
  /** Opens the screen's "Sort and filter" sheet. */
  onSort?: () => void;
  sorted?: boolean;
  children?: ReactNode;
}) {
  return (
    <div className="wps-controls" role="search">
      <div className="wps-search">
        <Search size={17} aria-hidden />
        <input type="search" aria-label={placeholder} placeholder={placeholder} value={query} onChange={(event) => onQuery(event.target.value)} />
        {query && <button type="button" className="wps-plain" aria-label="Clear search" onClick={() => onQuery('')}><X size={16} /></button>}
        {onSort && <button type="button" className={cn('wps-sort', sorted && 'is-on')} aria-label="Sort and filter" aria-haspopup="dialog" onClick={onSort}><ArrowDownUp size={17} /></button>}
      </div>
      {children && <div className="wps-pills">{children}</div>}
    </div>
  );
}
