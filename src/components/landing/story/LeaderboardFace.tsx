import { AgentHead } from './AgentHead';
import type { FeedAgent } from './FeedData';

export function LeaderboardFace({
  agent,
  crowned,
  animated,
  large = false,
}: {
  agent: FeedAgent;
  crowned: boolean;
  animated: boolean;
  large?: boolean;
}) {
  return (
    <div className={large ? 'lbs-champ' : 'lbs-mini'} data-lead={crowned} aria-hidden>
      <AgentHead
        agentId={agent.id}
        spriteIndex={agent.spriteIndex}
        color={agent.color}
        size={large ? 160 : 54}
        pose={large ? 'gaze' : 'rest'}
        crown={crowned ? 1 : null}
        reaction={crowned ? 3 : 0}
        animated={animated}
      />
      {large && crowned && (
        <div className="lbs-stars">
          {[0, 1, 2, 3].map((i) => (
            <svg key={i} viewBox="0 0 20 24">
              <path d="M10 0Q11 11 20 12Q11 13 10 24Q9 13 0 12Q9 11 10 0" fill="currentColor" />
            </svg>
          ))}
        </div>
      )}
    </div>
  );
}
