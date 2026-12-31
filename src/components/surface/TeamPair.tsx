import { useState } from 'react';
import { resolveTicketLogo, teamColorPair } from '@/components/agents/AgentTicketShell';
import type { GamesSport } from '@/features/games/types';
import { teamAbbr } from '@/utils/teamAbbr';
import { thumbnailUrl } from '@/utils/thumbnailUrl';

export interface PairTeams {
  sport: GamesSport;
  awayTeam: string;
  homeTeam: string;
  awayAbbr: string;
  homeAbbr: string;
  awayLogo?: string | null;
  homeLogo?: string | null;
  player?: string | null;
  headshot?: string | null;
  playerSide?: 'away' | 'home' | null;
}

function Disc({ src, text, size, x = 0, y = 0, background, ink, photo }: {
  src: string | null; text: string; size: number; x?: number; y?: number; background: string; ink?: string; photo?: boolean;
}) {
  const [failed, setFailed] = useState(false);
  return (
    <span className="wps-disc" style={{ width: size, height: size, left: x, top: y, background, color: ink, fontSize: size * 0.34 }}>
      {src && !failed
        ? <img src={thumbnailUrl(src, size)} alt="" loading="lazy" className={photo ? 'is-photo' : undefined} onError={() => setFailed(true)} />
        : text}
    </span>
  );
}

/** Overlapping away and home logos. A player prop shows the player with their team's badge. */
export function TeamPair({ teams, scale = 1 }: { teams: PairTeams; scale?: number }) {
  const { sport } = teams;
  const side = (which: 'away' | 'home') => {
    const name = which === 'away' ? teams.awayTeam : teams.homeTeam;
    const given = which === 'away' ? teams.awayAbbr : teams.homeAbbr;
    // Some sources, and picks saved before this was fixed, carry a whole name here.
    const abbr = given && given.length <= 4 ? given : teamAbbr(given || name, sport);
    const { primary, secondary } = teamColorPair(name, sport, abbr);
    return {
      src: (which === 'away' ? teams.awayLogo : teams.homeLogo) || resolveTicketLogo(name, sport, abbr),
      text: abbr,
      background: `linear-gradient(135deg, ${primary}, ${secondary})`,
    };
  };
  const box = { width: 43 * scale, height: 47 * scale };
  if (teams.player) {
    const initials = teams.player.split(' ').map((word) => word[0]).slice(0, 2).join('');
    return (
      <span className="wps-pair" style={box} aria-hidden>
        <Disc src={teams.headshot ?? null} text={initials} size={37 * scale} background="var(--wps-muted)" ink="var(--wps-dim)" photo />
        {teams.playerSide && <Disc {...side(teams.playerSide)} size={22 * scale} x={19 * scale} y={24 * scale} />}
      </span>
    );
  }
  return (
    <span className="wps-pair" style={box} aria-hidden>
      <Disc {...side('away')} size={29 * scale} />
      <Disc {...side('home')} size={29 * scale} x={12 * scale} y={18 * scale} />
    </span>
  );
}
