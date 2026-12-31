import { useState, type ReactNode } from 'react';
import { Check, ChevronRight, Loader2 } from 'lucide-react';
import { AgentHead } from '@/components/agents/AgentHead';
import { Sheet } from '@/components/surface/Sheet';
import type { AgentWithPerformance } from '@/types/agent';
import { boardCount, METRICS, sportScope, stamp, SWARM_LABELS, type SportReport, type SwarmBoard, type SwarmLine, type SwarmMetric, type SwarmReport } from './swarm';
import './agentSwarm.css';

type AgentFace = Pick<AgentWithPerformance, 'id' | 'name' | 'sprite_index' | 'avatar_color'>;
type Page = 'info' | SwarmMetric;

const NODES = [[24, 5], [41, 15], [41, 33], [24, 43], [7, 33], [7, 15]];

export function SwarmGlyph({ size = 38 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 48 48" fill="none" stroke="#52e89a" strokeWidth="1.25" aria-hidden>
      <path d={`M${NODES.map((node) => node.join(' ')).join('L')}Z`} opacity="0.42" />
      {[0, 2, 4].map((index) => <path key={index} d={`M24 24L${NODES[index].join(' ')}`} opacity="0.8" />)}
      {NODES.map(([x, y], index) => <circle key={index} cx={x} cy={y} r={index % 2 ? 3 : 3.5} fill="#52e89a" stroke="none" />)}
      <circle cx="24" cy="24" r="9" fill="#1f684b" stroke="none" /><circle cx="24" cy="24" r="5" fill="#a2ffd2" stroke="none" />
    </svg>
  );
}

function Rows({ rows }: { rows: Array<{ label: string; detail?: string; value: ReactNode }> }) {
  return (
    <div className="wps-inset">
      {rows.map((row) => (
        <div key={row.label} className="wps-line">
          <span>{row.label}{row.detail && <small className="wps-dim" style={{ display: 'block', marginTop: 2 }}>{row.detail}</small>}</span>
          <b className="wps-num">{row.value}</b>
        </div>
      ))}
    </div>
  );
}

const lineRows = (lines: SwarmLine[]) => lines.map((line) => ({ label: line.label, value: line.count.toLocaleString('en-US') }));

function boardNote(board: SwarmBoard, name: string): string | null {
  if (board.status === 'notCovered') return `WagerProof doesn’t screen ${name} for this league.`;
  if (board.status === 'notPosted') return `No ${name} posted yet.`;
  if (board.status === 'unavailable') return 'These didn’t load. Close this and try again.';
  return null;
}

function SportBreakdown({ sport, metric }: { sport: SportReport; metric: SwarmMetric }) {
  const note = (text: string) => <p className="wps-dim wps-small" style={{ padding: '0 16px' }}>{text}</p>;
  if (!sport.games) return note('The schedule didn’t load.');
  if (metric === 'games') return sport.games.length ? <Rows rows={lineRows(sport.games)} /> : note('No upcoming games.');
  if (!sport.games.length) return note('No upcoming games.');
  if (metric === 'props') {
    const text = boardNote(sport.propBoard, 'player props');
    return text ? note(text) : <Rows rows={lineRows(sport.propBoard.screened)} />;
  }
  const boards = [['Game picks', sport.gameBoard, 'game picks'], ['Player props', sport.propBoard, 'player props']] as const;
  return (
    <Rows rows={boards.filter(([, board]) => board.status !== 'notCovered').map(([label, board, name]) => ({
      label,
      detail: boardNote(board, name) ?? (board.shortlisted.map((line) => line.phrase).join(' · ') || undefined),
      value: boardCount(board, 'shortlisted')?.toLocaleString('en-US') ?? '—',
    }))} />
  );
}

function Breakdown({ metric, report, agent }: { metric: SwarmMetric; report: SwarmReport; agent: string }) {
  const intro = {
    games: `Upcoming games in ${agent}’s sports. Each game counts once, regardless of how many props are available.`,
    props: 'One entry per game, player and market. The same prop at several sportsbooks counts once.',
    shortlist: `The shortlist combines qualifying game picks and player props. ${agent} reviews both against your settings.`,
  }[metric];
  return (
    <>
      <p className="wps-dim wps-small" style={{ padding: '6px 16px 0' }}>{intro}</p>
      {report.sports.map((sport) => (
        <section key={sport.sport}>
          <h3 className="wps-inset-head">{sportScope(sport)}</h3>
          <SportBreakdown sport={sport} metric={metric} />
        </section>
      ))}
      {metric === 'games' && <p className="wps-foot">Days are in Eastern time. Games leave the count at kickoff or tip-off.</p>}
    </>
  );
}

function Info({ report, agent }: { report: SwarmReport; agent: AgentFace }) {
  const sources = report.sports.flatMap((sport) => {
    const prefix = report.sports.length > 1 ? `${SWARM_LABELS[sport.sport]} ` : '';
    return [
      sport.gameBoard.updatedAt && `${prefix}game picks updated ${stamp(sport.gameBoard.updatedAt)}`,
      sport.propBoard.updatedAt && `${prefix}player props updated ${stamp(sport.propBoard.updatedAt)}`,
    ].filter((text): text is string => Boolean(text)).map((text) => text.charAt(0).toUpperCase() + text.slice(1));
  });
  return (
    <div className="swarm-info">
      <section>
        <SwarmGlyph size={44} />
        <div><h3 className="wps-h3">Agent Swarm is always on.</h3>
          <p className="wps-dim">Even while you’re away, WagerProof’s models regularly check game lines and player props to build a shortlist for {agent.name}.</p></div>
      </section>
      <section>
        <AgentHead agentId={agent.id} spriteIndex={agent.sprite_index} color={agent.avatar_color} size={44} />
        <div><h3 className="wps-h3">{agent.name} applies your strategy.</h3>
          <p className="wps-dim">{agent.name} can search the full board, test picks against past results and check live odds and injury news. Only picks that fit your strategy make the cut.</p></div>
      </section>
      <Rows rows={METRICS.map((metric) => ({ label: metric.title, value: report.counts[metric.id]?.toLocaleString('en-US') ?? '—' }))} />
      {sources.length > 0 && <ul className="wps-dim wps-small">{sources.map((text) => <li key={text}>{text}</li>)}</ul>}
      <p className="wps-foot">Agent Swarm is WagerProof’s own scheduled research. It doesn’t use other people’s agents, their picks or the leaderboard.</p>
    </div>
  );
}

/**
 * The research waiting for an agent, on its owner's Picks tab. `compact` is one line above
 * tickets that are already open. Reading it never starts a review; only the button does.
 */
export function AgentSwarmCard({ agent, report, loading, compact, repeat, onReview, onReload }: {
  agent: AgentFace; report: SwarmReport | null; loading: boolean; compact: boolean; repeat: boolean; onReview: () => void; onReload: () => void;
}) {
  const [page, setPage] = useState<Page | null>(null);
  if (compact && (!report || report.unavailable)) return null;
  const metric = METRICS.find((item) => item.id === page);
  const label = report && (
    <button type="button" className="swarm-label" aria-haspopup="dialog" onClick={() => setPage('info')}>
      <SwarmGlyph />
      <span><strong>{report.headline}</strong>{report.asOf && <small className="wps-num">As of {stamp(report.asOf)}</small>}</span>
      <ChevronRight size={16} aria-hidden />
    </button>
  );
  return (
    <section className={compact ? 'swarm is-compact' : 'swarm'} aria-label="Agent Swarm research" aria-busy={loading}>
      {report ? label : <p className="swarm-label"><SwarmGlyph /><span><strong>Loading Agent Swarm research…</strong></span><Loader2 size={18} className="animate-spin" aria-hidden /></p>}
      {!compact && report && (
        <>
          <p className="swarm-copy" style={{ marginTop: 12 }}>{report.summary(agent.name)}</p>
          {report.partial && (
            <p className="wps-line swarm-partial">
              <span>{report.unavailable ? 'The research didn’t load.' : 'Some research didn’t load, so these counts are incomplete.'}</span>
              <button type="button" disabled={loading} onClick={onReload}>Try again</button>
            </p>
          )}
          {!report.unavailable && (
            <ul className="swarm-rail">
              {METRICS.map((item) => (
                <li key={item.id}>
                  <i aria-hidden><Check size={11} strokeWidth={3} /></i>
                  <button type="button" aria-haspopup="dialog" onClick={() => setPage(item.id)}>
                    <span>{item.title}</span>
                    <b className="wps-num" data-metric={item.id}>{report.counts[item.id]?.toLocaleString('en-US') ?? <span aria-label="not available">—</span>}</b>
                    <ChevronRight size={13} aria-hidden />
                  </button>
                </li>
              ))}
            </ul>
          )}
        </>
      )}
      {!compact && (
        <div className="swarm-check">
          <AgentHead agentId={agent.id} spriteIndex={agent.sprite_index} color={agent.avatar_color} size={31} />
          <div>
            <strong>{repeat ? `Check again with ${agent.name}` : `One last check from ${agent.name}`}</strong>
            <p className="swarm-copy">{repeat
              ? 'This uses one more review. I’ll check for new opportunities at the latest prices.'
              : 'Odds can change. I’ll check the latest prices and only share picks that still fit your strategy.'}</p>
          </div>
          <button type="button" className="swarm-review" onClick={onReview}>{repeat ? 'Check again' : 'Review today’s picks'}</button>
        </div>
      )}
      {report && (
        <Sheet open={page !== null} onOpenChange={(open) => { if (!open) setPage(null); }} title={metric?.title ?? 'How Agent Swarm works'} done={metric ? 'Done' : 'Got it'}>
          {metric ? <Breakdown metric={metric.id} report={report} agent={agent.name} /> : <Info report={report} agent={agent} />}
        </Sheet>
      )}
    </section>
  );
}

/** "NFL · Week 16" when exactly one of the agent's leagues has games. */
export function swarmHeading(report: SwarmReport | null): string | undefined {
  const live = report?.sports.filter((sport) => sport.games?.length) ?? [];
  return live.length === 1 ? sportScope(live[0]) : undefined;
}
