import { useEffect, useId, useMemo, useRef } from 'react';
import { cn } from '@/lib/utils';
import { DEFAULT_AGENT_COLOR, getPrimaryColor } from '@/utils/agentColors';
import { agentSpriteIndex } from '@/utils/agentSprites';
import {
  crownLayers, crownStops, GAZE_POSE, headPaths, livePose, REACTION_SECONDS, reactionPose, REST_POSE, SLEEP_POSE, type HeadMood,
} from './agentHeadGeometry';

type Tick = (seconds: number) => void;
const heads = new Set<Tick>();
let frame = 0;
let last = 0;

// One clock for every face on the page, at half rate. A list can show dozens.
function run(now: number) {
  if (now - last > 30) {
    last = now;
    heads.forEach((tick) => tick(now / 1000));
  }
  frame = heads.size ? requestAnimationFrame(run) : 0;
}

function animate(tick: Tick): () => void {
  heads.add(tick);
  if (!frame) frame = requestAnimationFrame(run);
  return () => { heads.delete(tick); };
}

interface AgentHeadProps {
  agentId: string;
  /** avatar_profiles.sprite_index; falls back to a stable hash of the id. */
  spriteIndex?: number | null;
  color?: string | null;
  size?: number;
  /** Lets a still row of small faces stay quiet. Reduced motion always wins. */
  animated?: boolean;
  /** "gaze" looks left, toward the pick a feed row is about. "sleep" is a paused agent. */
  pose?: HeadMood;
  /** Leaderboard place. Gold, silver and bronze are jeweled; lower places get a plain circlet. */
  crown?: number | null;
  /** Raise it by one to make the face hop, smile or wink. */
  reaction?: number;
  className?: string;
  title?: string;
}

const STILL = { rest: REST_POSE, gaze: GAZE_POSE, sleep: SLEEP_POSE };

/** The agent's face, drawn as the native apps draw it: one flat solid and two white eyes. */
export function AgentHead({
  agentId, spriteIndex, color, size = 54, animated = true, pose = 'rest', crown, reaction = 0, className, title,
}: AgentHeadProps) {
  const id = useId().replace(/:/g, '');
  const svg = useRef<SVGSVGElement>(null);
  const clip = useRef<SVGPathElement>(null);
  const body = useRef<SVGPathElement>(null);
  const eyes = useRef<SVGPathElement>(null);
  const crownBack = useRef<SVGGElement>(null);
  const crownFront = useRef<SVGGElement>(null);
  const reacted = useRef({ count: reaction, at: -Infinity });
  const shape = agentSpriteIndex(agentId, spriteIndex);
  const tint = getPrimaryColor(color || DEFAULT_AGENT_COLOR);
  const rank = crown && crown > 0 ? crown : null;
  const still = useMemo(() => headPaths(shape, STILL[pose]), [shape, pose]);
  const stillCrown = useMemo(() => (rank ? crownLayers(shape, STILL[pose], rank, tint, `sheen${id}`) : null), [shape, pose, rank, tint, id]);

  if (reacted.current.count !== reaction) reacted.current = { count: reaction, at: performance.now() / 1000 };

  useEffect(() => {
    if (!animated || !svg.current || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    const seed = [...agentId].reduce((sum, letter) => (sum * 31 + letter.charCodeAt(0)) % 997, 0);
    let stop: (() => void) | null = null;
    // Paths are written straight to the DOM. A React render per frame would cost far more.
    const tick = (seconds: number) => {
      const base = livePose(pose, seconds, seed, size < 80);
      const age = seconds - reacted.current.at;
      const now = age < REACTION_SECONDS ? reactionPose(base, age, reacted.current.count) : base;
      const next = headPaths(shape, now);
      clip.current?.setAttribute('d', next.body);
      body.current?.setAttribute('d', next.body);
      eyes.current?.setAttribute('d', next.eyes);
      if (rank && crownBack.current && crownFront.current) {
        const layers = crownLayers(shape, now, rank, tint, `sheen${id}`);
        crownBack.current.innerHTML = layers.back;
        crownFront.current.innerHTML = layers.front;
      }
    };
    const watcher = new IntersectionObserver(([entry]) => {
      stop?.();
      stop = entry.isIntersecting ? animate(tick) : null;
    });
    watcher.observe(svg.current);
    return () => { watcher.disconnect(); stop?.(); };
  }, [animated, agentId, shape, pose, rank, tint, id, size]);

  return (
    <svg
      ref={svg}
      viewBox="-54 -54 108 108"
      width={size}
      height={size}
      className={cn('block flex-none overflow-visible', className)}
      role={title ? 'img' : undefined}
      aria-label={title}
      aria-hidden={title ? undefined : true}
    >
      <clipPath id={`head${id}`}><path ref={clip} d={still.body} /></clipPath>
      {rank && (
        <linearGradient id={`sheen${id}`} gradientUnits="userSpaceOnUse" x1="-34" x2="34" y1="0" y2="0">
          {crownStops(rank, tint).stops.map(([offset, stop]) => <stop key={offset} offset={offset} style={{ stopColor: stop }} />)}
        </linearGradient>
      )}
      {/* Markup comes from crownLayers, never from user text. */}
      {stillCrown && <g ref={crownBack} dangerouslySetInnerHTML={{ __html: stillCrown.back }} />}
      <path ref={body} d={still.body} fill={tint} />
      <path ref={eyes} d={still.eyes} fill="#fff" clipPath={`url(#head${id})`} />
      {stillCrown && <g ref={crownFront} dangerouslySetInnerHTML={{ __html: stillCrown.front }} />}
      {pose === 'sleep' && [0, 1, 2].map((step) => (
        <path key={step} className="wps-zzz" style={{ animationDelay: `${-1.2 * step}s` }} d="M-5 -5H5L-5 5H5" />
      ))}
    </svg>
  );
}
