import { useEffect, useState } from 'react';
import { Copy, Lock, Moon, Zap } from 'lucide-react';
import { GradeButton, SportCircles } from '@/components/surface/AgentBits';
import { cn } from '@/lib/utils';
import type { AgentWithPerformance } from '@/types/agent';
import type { AgentGrade } from '@/utils/agentGrade';
import { AgentHead } from '../AgentHead';
import type { AgentMessage } from './agentStatus';
import { signedUnits } from './ticketFormat';

interface AgentDetailHeroProps {
  agent: AgentWithPerformance;
  isOwner: boolean;
  canSeePicks: boolean;
  grade?: AgentGrade | null;
  /** What the agent is "saying", from its own record and tickets. Null keeps it quiet. */
  message: AgentMessage | null;
  isFollowing: boolean;
  followPending: boolean;
  onToggleFollow: () => void;
  onToggleAutopilot: (on: boolean) => void;
  togglePending: boolean;
  onCopyBuild: () => void;
}

/** The native profile header: the face, its name and grade, then four flat stats. */
export function AgentDetailHero(props: AgentDetailHeroProps) {
  const { agent, isOwner, canSeePicks, message } = props;
  const [presses, setPresses] = useState(0);
  const [speaking, setSpeaking] = useState(false);
  const update = message?.update;
  // The bubble arrives just after the face, and starts over when the news changes.
  useEffect(() => {
    setPresses(0);
    setSpeaking(false);
    if (!update) return;
    const timer = window.setTimeout(() => setSpeaking(true), 360);
    return () => window.clearTimeout(timer);
  }, [agent.id, update]);
  const lines = message ? [message.update, ...message.followUps] : [];
  const line = lines[presses % Math.max(lines.length, 1)];
  const press = () => setPresses((count) => count + 1);
  const perf = agent.performance;
  const net = perf?.net_units ?? 0;
  const streak = perf?.current_streak ?? 0;
  const autopilot = agent.is_active && agent.auto_generate;
  const stats = [
    { label: 'Record', value: perf ? `${perf.wins}–${perf.losses}${perf.pushes ? `–${perf.pushes}` : ''}` : '0–0' },
    { label: 'Net units', value: canSeePicks ? signedUnits(net) : <Lock size={16} aria-label="Pro only" />, tone: !canSeePicks || net === 0 ? '' : net > 0 ? 'wps-green' : 'wps-red' },
    { label: 'Win rate', value: perf?.win_rate ? `${(perf.win_rate * 100).toFixed(1)}%` : '—' },
    { label: 'Streak', value: streak ? (streak > 0 ? `W${streak}` : `L${-streak}`) : '—', tone: streak > 0 ? 'wps-green' : streak < 0 ? 'wps-red' : '' },
  ];
  return (
    <header className="wps-hero">
      <div className="wps-stage">
        {speaking && line && <button key={line} type="button" className="wps-bubble" aria-live="polite" onClick={press}>{line}</button>}
        <button type="button" className="wps-headbutton" aria-label={`Say hi to ${agent.name}`} onClick={press}>
          <AgentHead agentId={agent.id} spriteIndex={agent.sprite_index} color={agent.avatar_color} size={98} pose={agent.is_active ? 'rest' : 'sleep'} reaction={presses} />
        </button>
      </div>
      <h2 className="wps-name">{agent.name}<GradeButton grade={props.grade} /></h2>
      <div className="wps-mode">
        <SportCircles sports={agent.preferred_sports} size={26} />
        {isOwner && (
          <>
            <i aria-hidden />
            <span>
              {agent.is_active ? <Zap size={14} fill="currentColor" strokeWidth={0} /> : <Moon size={14} fill="currentColor" strokeWidth={0} />}
              {!agent.is_active ? 'Paused' : 'Autopilot'}
              <button
                type="button"
                role="switch"
                aria-checked={autopilot}
                aria-label="Autopilot"
                className="wps-switch is-small"
                disabled={props.togglePending}
                onClick={() => props.onToggleAutopilot(!autopilot)}
              />
            </span>
          </>
        )}
      </div>
      <dl className="wps-stats">
        {stats.map((stat) => <div key={stat.label}><dt>{stat.label}</dt><dd className={cn(stat.tone)} style={{ display: 'grid', placeItems: 'center' }}>{stat.value}</dd></div>)}
      </dl>
      {!isOwner && (
        <div className="wps-actions">
          <button type="button" className={cn('wps-btn', !props.isFollowing && 'is-prominent')} aria-pressed={props.isFollowing} disabled={props.followPending} onClick={props.onToggleFollow}>
            {props.isFollowing ? 'Following' : 'Follow'}
          </button>
          <button type="button" className="wps-btn" onClick={props.onCopyBuild}><Copy size={16} />Copy build</button>
        </div>
      )}
    </header>
  );
}
