import type { Sport } from '@/types/agent';

export function TicketSportIcon({ sport, className }: { sport: Sport; className?: string }) {
  if (sport === 'nfl' || sport === 'cfb') {
    return (
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="1.8"
        className={className}
        aria-hidden
      >
        <path
          d="M4.5 15.5c-2.2-2.2.8-7.8 4-11 3.2-3.2 8.8-6.2 11-4 2.2 2.2-.8 7.8-4 11-3.2 3.2-8.8 6.2-11 4Z"
          transform="translate(0 4) scale(.82)"
        />
        <path d="m9 10 5 5m-3.8-6.2 5 5M12 9.8l-2 2m4.2.2-2 2" />
      </svg>
    );
  }
  if (sport === 'nba' || sport === 'ncaab') {
    return (
      <svg
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        strokeWidth="1.8"
        className={className}
        aria-hidden
      >
        <circle cx="12" cy="12" r="9" />
        <path d="M3.5 9.5c5.8.2 10.8 4.2 13 9.3M20.5 14.5C14.7 14.3 9.7 10.3 7.5 5M12 3c-2.2 5.3-2.2 12.7 0 18" />
      </svg>
    );
  }
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" className={className} aria-hidden>
      <circle cx="12" cy="12" r="9" />
      <path d="M8.2 4.1c1.2 2.2 1.2 4.4 0 6.2S7 14.4 8.2 19.9M15.8 4.1c-1.2 2.2-1.2 4.4 0 6.2s1.2 4.1 0 9.6" />
      <path d="m7.5 7 1.8.8m-2 2.2 1.8.8m7.4-3.8-1.8.8m2 2.2-1.8.8" />
    </svg>
  );
}
