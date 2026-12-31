import { DEFAULT_AGENT_COLOR } from '@/utils/agentColors';
import { AgentHead } from '../AgentHead';

interface AgentAvatarTileProps {
  /** Seed for the head shape (stable per agent, matches iOS and Android). */
  agentId: string;
  /** avatar_profiles.sprite_index override (0-7) when the user picked one. */
  spriteIndexOverride?: number | null;
  color: string | null | undefined;
  size?: number;
  className?: string;
  /** Leaderboard place, worn as a crown. */
  crown?: number | null;
  /** A paused agent keeps its eyes shut. */
  asleep?: boolean;
}

/** The agent's animated head at list size. The native apps draw it bare, with no tile behind it. */
export function AgentAvatarTile({ agentId, spriteIndexOverride, color, size = 52, className, crown, asleep }: AgentAvatarTileProps) {
  return <AgentHead agentId={agentId} spriteIndex={spriteIndexOverride} color={color || DEFAULT_AGENT_COLOR} size={size} className={className} crown={crown} pose={asleep ? 'sleep' : 'rest'} />;
}
