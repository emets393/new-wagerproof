import { cn } from '@/lib/utils';
import type { AgentPerformance } from '@/types/agent';

function formBuckets(performance: AgentPerformance | null): Array<{ wins: number; losses: number }> {
  if (!performance) return [];
  const wins = performance.wins;
  const losses = performance.losses;
  const total = wins + losses;
  if (total <= 0) return [];

  // Stable FNV-1a seed + LCG, mirroring the native card's deterministic
  // distribution. The totals are real; only their recent-day grouping is
  // synthesized until the list query carries daily grading dates.
  let state = 0x811c9dc5;
  for (let index = 0; index < performance.avatar_id.length; index += 1) {
    state ^= performance.avatar_id.charCodeAt(index);
    state = Math.imul(state, 0x01000193) >>> 0;
  }
  state |= 1;
  const next = () => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return state;
  };

  const sequence = [
    ...Array.from({ length: wins }, () => true),
    ...Array.from({ length: losses }, () => false),
  ];
  for (let index = sequence.length - 1; index > 0; index -= 1) {
    const swapIndex = next() % (index + 1);
    [sequence[index], sequence[swapIndex]] = [sequence[swapIndex], sequence[index]];
  }

  const bucketCount = Math.min(7, Math.max(3, Math.floor(total / 4)));
  const buckets = Array.from({ length: bucketCount }, () => ({ wins: 0, losses: 0 }));
  sequence.forEach((win, index) => {
    const bucket = Math.floor((index * bucketCount) / sequence.length);
    if (win) buckets[bucket].wins += 1;
    else buckets[bucket].losses += 1;
  });
  return buckets;
}

export function AgentFormChart({ performance }: { performance: Pick<AgentPerformance, 'avatar_id' | 'wins' | 'losses' | 'current_streak'> | null }) {
  const buckets = formBuckets(performance);
  const streak = performance?.current_streak ?? 0;
  const maxTotal = Math.max(1, ...buckets.map((bucket) => bucket.wins + bucket.losses));
  const streakClass = streak > 0
    ? 'bg-emerald-500/[0.14] text-emerald-500'
    : streak < 0
      ? 'bg-red-500/[0.14] text-red-500'
      : 'bg-muted text-muted-foreground';

  return (
    <div className="flex h-[50px] w-24 shrink-0 flex-col items-end gap-1.5">
      <span className={cn('rounded-full px-1.5 py-0.5 text-[9px] font-semibold leading-none', streakClass)}>
        Streak <strong className="font-black">{streak === 0 ? '—' : streak > 0 ? `W${streak}` : `L${Math.abs(streak)}`}</strong>
      </span>
      {buckets.length === 0 ? (
        <div className="flex h-7 w-full items-center">
          <div className="w-full border-t-2 border-dotted border-muted-foreground/40" />
        </div>
      ) : (
        <div className="flex h-7 items-end gap-[3px]" aria-label="Recent win and loss form">
          {buckets.map((bucket, index) => {
            const total = bucket.wins + bucket.losses;
            const totalHeight = (total / maxTotal) * 28;
            const winHeight = total > 0 ? (bucket.wins / total) * totalHeight : 0;
            const lossHeight = totalHeight - winHeight;
            return (
              <div key={index} className="flex h-7 w-2 flex-col justify-end gap-px">
                {bucket.losses > 0 && (
                  <span className="w-2 rounded-sm bg-red-500" style={{ height: Math.max(2, lossHeight) }} />
                )}
                {bucket.wins > 0 && (
                  <span className="w-2 rounded-sm bg-emerald-500" style={{ height: Math.max(2, winHeight) }} />
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
