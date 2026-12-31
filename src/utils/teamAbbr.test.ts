import { describe, expect, it } from 'vitest';
import { teamAbbr } from './teamAbbr';

describe('teamAbbr', () => {
  it('knows teams by city, full name and code', () => {
    expect(teamAbbr('Boston', 'nba')).toBe('BOS');
    expect(teamAbbr('New York', 'nba')).toBe('NYK');
    expect(teamAbbr('New York Knicks', 'nba')).toBe('NYK');
    expect(teamAbbr('BOS', 'nba')).toBe('BOS');
    expect(teamAbbr('Kansas City', 'nfl')).toBe('KC');
    expect(teamAbbr('Kansas City Chiefs', 'nfl')).toBe('KC');
    expect(teamAbbr('GB', 'nfl')).toBe('GB');
    expect(teamAbbr('New York Yankees', 'mlb')).toBe('NYY');
    expect(teamAbbr('Ohio State', 'cfb')).toBe('OSU');
  });
  it('keeps league codes on full-name agent tickets', () => {
    expect(teamAbbr('Denver Nuggets', 'nba')).toBe('DEN');
    expect(teamAbbr('Minnesota Timberwolves', 'nba')).toBe('MIN');
    expect(teamAbbr('Miami Heat', 'nba')).toBe('MIA');
    expect(teamAbbr('Boston Celtics', 'nba')).toBe('BOS');
    expect(teamAbbr('Denver Broncos', 'nfl')).toBe('DEN');
  });
  it('uses initials for a school it has no code for, never the start of a word', () => {
    expect(teamAbbr('San Diego State', 'ncaab')).toBe('SDS');
    expect(teamAbbr('Saint Mary\'s (CA)', 'ncaab')).toBe('SMC');
    expect(teamAbbr('Gonzaga', 'ncaab')).toBe('GON');
    expect(teamAbbr('UConn', 'ncaab')).toBe('UCO');
  });
  it('returns an empty label for a missing team', () => {
    expect(teamAbbr('', 'nba')).toBe('');
  });
});
