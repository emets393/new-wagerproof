import { cn } from '@/lib/utils';
import type { Sport } from '@/types/agent';
import { TicketSportIcon } from '@/components/agents/AgentTicketShell';

/** Overlapping sport-icon coins — compact enough that 4–5 sports never wrap. */
export function SportIconCluster({
  sports,
  size = 18,
  className,
}: {
  sports: Sport[];
  size?: number;
  className?: string;
}) {
  if (!sports.length) return null;
  return (
    <div
      className={cn('flex flex-nowrap items-center', className)}
      aria-label={sports.map((s) => s.toUpperCase()).join(', ')}
    >
      {sports.map((sport, i) => (
        <span
          key={sport}
          title={sport.toUpperCase()}
          className="relative grid shrink-0 place-items-center rounded-full border border-black/10 bg-muted text-foreground dark:border-white/15 dark:bg-white/10"
          style={{
            width: size,
            height: size,
            marginLeft: i === 0 ? 0 : -7,
            zIndex: sports.length - i,
          }}
        >
          <TicketSportIcon sport={sport} className="h-[55%] w-[55%]" />
        </span>
      ))}
    </div>
  );
}
