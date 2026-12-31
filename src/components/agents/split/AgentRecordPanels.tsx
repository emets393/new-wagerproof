import { trackEvent } from '@/lib/mixpanel';
import { useMemo, useState } from 'react';
import { ChevronDown, History, RotateCw, Search } from 'lucide-react';
import { MenuPill } from '@/components/surface/FeedControls';
import { PICK_RESULTS, SPORTS } from '@/types/agent';
import { AgentTicketRow } from './AgentTicketRow';
import type { AgentHistoryItem } from './AgentPicksSection';
import { signedUnits, ticketView } from './ticketFormat';

const dayLabel = (date: string) => new Date(`${date}T12:00:00`).toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' });

function TicketHistory({ items, accent, onOpen }: { items: AgentHistoryItem[]; accent: string; onOpen: (id: string) => void }) {
  const [query, setQuery] = useState('');
  const [sport, setSport] = useState('all');
  const [result, setResult] = useState('all');
  const [limit, setLimit] = useState(40);
  const rows = useMemo(() => items.map((item) => ({ item, view: ticketView(item), sport: item.kind === 'pick' ? item.pick.sport : item.parlay.sport })), [items]);
  const needle = query.trim().toLowerCase();
  const found = rows.filter((row) => (sport === 'all' || row.sport === sport) && (result === 'all' || row.view.result === result)
    && (!needle || [row.view.title, row.view.detail, row.view.reasoning, row.view.teams?.awayTeam, row.view.teams?.homeTeam].some((text) => text?.toLowerCase().includes(needle))));
  return (
    <div>
      <div className="wps-search" style={{ margin: '4px 0 0' }}>
        <Search size={17} aria-hidden />
        <input type="search" aria-label="Search pick history" placeholder="Search teams, picks…" value={query} onChange={(event) => setQuery(event.target.value)} />
      </div>
      <div className="wps-pills" style={{ padding: 0 }}>
        <MenuPill label={sport === 'all' ? 'Sport' : sport.toUpperCase()} active={sport !== 'all'} value={sport} onChange={setSport} options={[{ value: 'all', label: 'All sports' }, ...SPORTS.map((value) => ({ value, label: value.toUpperCase() }))]} />
        <MenuPill label={result === 'all' ? 'Result' : result[0].toUpperCase() + result.slice(1)} active={result !== 'all'} value={result} onChange={setResult} options={[{ value: 'all', label: 'All results' }, ...PICK_RESULTS.map((value) => ({ value, label: value[0].toUpperCase() + value.slice(1) }))]} />
      </div>
      {found.length === 0 && <p className="wps-dim" style={{ padding: '24px 0' }}>No tickets match.</p>}
      {found.slice(0, limit).map(({ item, view }, index) => (
        <div key={view.id}>
          {(index === 0 || found[index - 1].view.date !== view.date) && <p className="wps-day">{dayLabel(view.date)}</p>}
          <AgentTicketRow item={item} accent={accent} onOpen={() => onOpen(view.id)} />
        </div>
      ))}
      {found.length > limit && <button type="button" className="wps-link" onClick={() => setLimit(limit + 40)}>Show more</button>}
    </div>
  );
}

/** Open tickets first, then the last week by day, then everything on request. */
export function AgentTickets({ title, items, today, accent, loading, onOpen, onRun, running }: {
  /** The slate these picks are for, such as "NFL · Week 16". */
  title?: string;
  items: AgentHistoryItem[];
  today: string;
  accent: string;
  loading: boolean;
  onOpen: (id: string) => void;
  /** Owner only, and only while the Agent Swarm card isn't already offering it. */
  onRun?: () => void;
  running: boolean;
}) {
  const [showAll, setShowAll] = useState(false);
  const result = (item: AgentHistoryItem) => (item.kind === 'pick' ? item.pick.result : item.parlay.result);
  // Today onward, not only today: football agents pick games days ahead.
  const open = items.filter((item) => result(item) === 'pending' && item.date >= today);
  // Today and the six days before it, the same window as Performance.
  const weekStart = new Date(Date.parse(`${today}T12:00:00Z`) - 6 * 86_400_000).toISOString().slice(0, 10);
  const week = items.filter((item) => result(item) !== 'pending' && item.date >= weekStart && item.date <= today);
  const shown = week.slice(0, 8);
  const count = (value: string) => week.filter((item) => result(item) === value).length;
  const net = week.reduce((sum, item) => sum + (ticketView(item).net ?? 0), 0);
  const row = (item: AgentHistoryItem) => {
    const id = item.kind === 'pick' ? item.pick.id : item.parlay.id;
    return <AgentTicketRow key={id} item={item} accent={accent} onOpen={() => onOpen(id)} />;
  };
  if (loading) return <div className="wps-skeleton" style={{ margin: '22px 0' }} aria-hidden />;
  return (
    <section className="wps-block">
      <div className="wps-line">
        <h3 className="wps-h2">{title ?? 'Today’s picks'}</h3>
        {onRun && (
          <button type="button" className="wps-link wps-dim" style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }} disabled={running} onClick={onRun}>
            <RotateCw size={14} />{running ? 'Checking…' : items.length ? 'Check again' : 'Check the board'}
          </button>
        )}
      </div>
      <div style={{ marginTop: 2 }}>
        {open.length ? open.map(row) : <p className="wps-dim" style={{ padding: '10px 0 18px' }}>No open picks right now.</p>}
      </div>
      {week.length > 0 && !showAll && (
        <>
          <div className="wps-line" style={{ padding: '22px 0 2px' }}>
            <h3 className="wps-h2">Last 7 days</h3>
            <span className="wps-num wps-small"><span className="wps-dim">{count('won')}–{count('lost')}{count('push') ? `–${count('push')}` : ''}</span> <b className={net >= 0 ? 'wps-green' : 'wps-red'}>{signedUnits(net)}</b></span>
          </div>
          {shown.map((item, index) => (
            <div key={item.kind === 'pick' ? item.pick.id : item.parlay.id}>
              {(index === 0 || shown[index - 1].date !== item.date) && <p className="wps-day">{dayLabel(item.date)}</p>}
              {row(item)}
            </div>
          ))}
        </>
      )}
      {items.length > 0 && (
        <button type="button" className="wps-more" aria-expanded={showAll} onClick={() => { if (!showAll) trackEvent('Pick History Opened'); setShowAll(!showAll); }}>
          <History size={18} className="wps-dim" />{showAll ? 'Hide full history' : 'Show full history'}
          <span className="wps-num" style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>{items.length}<ChevronDown size={16} style={{ transform: showAll ? 'rotate(180deg)' : undefined }} /></span>
        </button>
      )}
      {showAll && <TicketHistory items={items} accent={accent} onOpen={onOpen} />}
    </section>
  );
}
