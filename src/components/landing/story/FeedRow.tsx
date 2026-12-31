import { useState, type CSSProperties } from 'react';
import { ChevronRight } from 'lucide-react';
import { AgentHead } from './AgentHead';
import type { FeedAgent, FeedMarket, FeedPick } from './FeedData';

const MARKS: Record<FeedMarket, [glyph: string, color: string]> = {
  spread: ['±', '#3b82f6'],
  moneyline: ['ML', '#a855f7'],
  over: ['↑', '#22c55e'],
  under: ['↓', '#f59e0b'],
  other: ['•', '#94a3b8'],
};

function Disc({
  src,
  text,
  size,
  x = 0,
  y = 0,
  color,
  photo,
}: {
  src: string;
  text: string;
  size: number;
  x?: number;
  y?: number;
  color: string;
  photo?: boolean;
}) {
  const [loaded, setLoaded] = useState<string>();
  return (
    <span
      className="feed-disc"
      style={{ width: size, height: size, left: x, top: y, background: color, fontSize: size * 0.34 }}
    >
      {loaded !== src && text}
      <img
        src={src}
        alt=""
        className={photo ? 'is-photo' : undefined}
        style={{ position: 'absolute', opacity: loaded === src ? 1 : 0 }}
        onLoad={() => setLoaded(src)}
        onError={() => setLoaded(undefined)}
      />
    </span>
  );
}

function Pair({ teams, player }: Pick<FeedPick, 'teams' | 'player'>) {
  const [away, home] = teams;
  if (player) {
    const own = teams[player.side];
    return (
      <span className="feed-pair">
        <Disc src={player.photo} text={player.initials} size={37} color="#1f2422" photo />
        <Disc src={own.logo} text={own.abbr} size={22} x={19} y={24} color={own.color} />
      </span>
    );
  }
  return (
    <span className="feed-pair">
      <Disc src={away.logo} text={away.abbr} size={29} color={away.color} />
      <Disc src={home.logo} text={home.abbr} size={29} x={12} y={18} color={home.color} />
    </span>
  );
}

export function FeedFace({ agent, size, animated }: { agent: FeedAgent; size: number; animated: boolean }) {
  return (
    <AgentHead
      agentId={agent.id}
      spriteIndex={agent.spriteIndex}
      color={agent.color}
      size={size}
      pose="gaze"
      animated={animated}
    />
  );
}

/** The Picks page row (features/picks/PickRow.tsx) without its links, swipe and Watchlist. */
export function FeedRow({
  pick,
  picked,
  lit = false,
  animated,
}: {
  pick: FeedPick;
  /** An agent has taken it, so their face is on the row. */
  picked: boolean;
  /** It is being taken right now. */
  lit?: boolean;
  animated: boolean;
}) {
  const [glyph, color] = MARKS[pick.market];
  const agents = picked ? (pick.agents ?? []) : [];
  return (
    <div
      className={`feed-row${lit ? ' is-lit' : ''}`}
      style={{ '--agent': pick.agents?.[0].color } as CSSProperties}
    >
      <Pair teams={pick.teams} player={pick.player} />
      <span className="feed-copy">
        <span className="feed-title">
          <span className="feed-mark" style={{ '--mark': color } as CSSProperties}>
            {glyph}
          </span>
          <span>{pick.title}</span>
        </span>
        <span className="feed-meta">{pick.meta}</span>
        <span className="feed-reads">
          <span className={agents.length ? undefined : 'is-shown'}>
            <b>{pick.read[0]}</b> {pick.read[1]}
          </span>
          {pick.agents && (
            <span className={agents.length ? 'is-shown' : undefined}>
              <b>{pick.agents[0].name}</b> {pick.confidence}/5 confidence
            </span>
          )}
        </span>
      </span>
      <span className="feed-side">
        <span className="feed-odds">{pick.odds}</span>
        {agents.length ? (
          <span className="feed-heads">
            {agents.map((agent, index) => (
              <span key={agent.id} className="feed-head-in" style={{ '--step': index } as CSSProperties}>
                <FeedFace agent={agent} size={34} animated={animated} />
              </span>
            ))}
          </span>
        ) : (
          <ChevronRight size={17} className="feed-chevron" />
        )}
      </span>
    </div>
  );
}
