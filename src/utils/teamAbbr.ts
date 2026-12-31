import type { Sport } from '@/types/agent';
import { getCfbTeamAbbrFromAssets } from './cfbTeamAssets';
import { MLB_FALLBACK_BY_NAME } from './mlbTeamLogos';
import { getNflTeamAbbr } from './nflTeamAssets';
import { getCFBTeamInitials, getNBATeamInitials, getNCAABTeamInitials, getNFLTeamInitials } from './teamColors';

function mlbAbbr(name: string): string | null {
  const key = name.toLowerCase().replace(/[.'’]/g, '').replace(/\s+/g, ' ');
  const hit = MLB_FALLBACK_BY_NAME[key];
  if (hit) return hit.team;
  return Object.entries(MLB_FALLBACK_BY_NAME).find(([known]) => known.includes(key) || key.includes(known))?.[1].team ?? null;
}

function nflAbbr(name: string): string {
  // The tables are keyed by city, so "Kansas City Chiefs" is tried again without the nickname.
  for (const text of [name, name.replace(/\s+\S+$/, '')]) {
    const code = getNflTeamAbbr(text) ?? getNFLTeamInitials(text);
    if (code !== text.substring(0, 3).toUpperCase()) return code;
  }
  return name.substring(0, 3).toUpperCase();
}

/** Short code for a team given by city, school, full name or code: "New York" is NYK in the NBA. */
export function teamAbbr(teamName: string, sport: Sport): string {
  const name = teamName.trim();
  if (!name) return '';
  if (/^[A-Z][A-Z&]{1,3}$/.test(name)) return name;
  // The tables below answer an unknown team with its first three letters.
  const guess = name.substring(0, 3).toUpperCase();
  const known = sport === 'nfl' ? nflAbbr(name)
    : sport === 'nba' ? getNBATeamInitials(name)
      : sport === 'mlb' ? mlbAbbr(name) ?? guess
        : sport === 'cfb' ? getCfbTeamAbbrFromAssets(name) ?? getCFBTeamInitials(name) : getNCAABTeamInitials(name);
  // Pro team codes often equal the first three letters (DEN, MIN, BOS).
  if (sport === 'nba' || sport === 'nfl' || sport === 'mlb') return known;
  const words = name.split(/[^A-Za-z0-9&'’.]+/).filter(Boolean);
  // "San Diego State" and "San Jose State" would both read SAN.
  return known === guess && words.length > 1 ? words.map((word) => word[0]).join('').slice(0, 4).toUpperCase() : known;
}
