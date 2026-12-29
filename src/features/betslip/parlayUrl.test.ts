import { describe, expect, it } from 'vitest';
import { betslipUrl } from './parlayUrl';
import { hidesBetslipButton, rowsForTarget, selectionFromPick } from './match';
import type { BetslipLinkRow } from './types';

const dkProp = '0QA400422762#2418843037_13L42648Q1935105358Q20';

describe('betslipUrl', () => {
  it('uses the stored link for a single leg', () => {
    expect(betslipUrl('draftkings', [{
      bookmaker_key: 'draftkings',
      sid: 'abc',
      link: 'https://sportsbook.draftkings.com/?outcomes=abc',
    }])).toBe('https://sportsbook.draftkings.com/?outcomes=abc');
  });

  it('percent-encodes DraftKings prop sids in a parlay', () => {
    const url = betslipUrl('draftkings', [
      { bookmaker_key: 'draftkings', sid: 'line1', link: 'https://sportsbook.draftkings.com/?outcomes=line1' },
      { bookmaker_key: 'draftkings', sid: dkProp, link: `https://sportsbook.draftkings.com/?outcomes=${encodeURIComponent(dkProp)}` },
    ]);
    expect(url).toBe(`https://sportsbook.draftkings.com/?outcomes=line1,${encodeURIComponent(dkProp)}`);
    expect(url).not.toContain('#');
  });

  it('builds FanDuel parlays with plural positional lists', () => {
    const url = betslipUrl('fanduel', [
      { bookmaker_key: 'fanduel', sid: 's1', link: 'https://sportsbook.fanduel.com/addToBetslip?marketId=42.1&selectionId=s1' },
      { bookmaker_key: 'fanduel', sid: 's2', link: 'https://sportsbook.fanduel.com/addToBetslip?marketId=42.2&selectionId=s2' },
    ]);
    expect(url).toBe('https://sportsbook.fanduel.com/addToBetslip?marketIds=42.1,42.2&selectionIds=s1,s2');
  });

  it('builds Caesars and Fanatics parlays', () => {
    expect(betslipUrl('williamhill_us', [
      { bookmaker_key: 'williamhill_us', sid: 'a', link: 'https://sportsbook.caesars.com/betslip?selectionIds=a&dl=betslip' },
      { bookmaker_key: 'williamhill_us', sid: 'b', link: 'https://sportsbook.caesars.com/betslip?selectionIds=b&dl=betslip' },
    ])).toBe('https://sportsbook.caesars.com/betslip?selectionIds=a,b&dl=betslip');

    const fan = (id: string) =>
      `https://fanatics.onelink.me/5kut?deep_link_sub1=${encodeURIComponent(JSON.stringify({ legs: [{ eventId: 'e', marketId: 'm', selectionId: id }] }))}`;
    const url = betslipUrl('fanatics', [
      { bookmaker_key: 'fanatics', sid: '1', link: fan('1') },
      { bookmaker_key: 'fanatics', sid: '2', link: fan('2') },
    ]);
    expect(url).toContain('deep_link_sub1=');
    const payload = JSON.parse(new URL(url!).searchParams.get('deep_link_sub1') || '{}');
    expect(payload.legs).toHaveLength(2);
  });

  it('refuses templated or mixed-book parlays', () => {
    expect(betslipUrl('betmgm', [{ bookmaker_key: 'betmgm', sid: 'x', link: 'https://sports.{state}.betmgm.com' }])).toBeNull();
    expect(betslipUrl('draftkings', [
      { bookmaker_key: 'draftkings', sid: 'a', link: 'https://sportsbook.draftkings.com/?outcomes=a' },
      { bookmaker_key: 'fanduel', sid: 'b', link: 'https://sportsbook.fanduel.com/addToBetslip?marketId=1&selectionId=b' },
    ])).toBeNull();
  });
});

describe('match rules', () => {
  it('hides team totals and first-half picks', () => {
    expect(hidesBetslipButton({ betType: 'team_total' })).toBe(true);
    expect(hidesBetslipButton({ selection: 'Buffalo Bills 1H -1.5' })).toBe(true);
    expect(hidesBetslipButton({ period: 'h1', selection: 'Over 17.5' })).toBe(true);
    expect(hidesBetslipButton({ betType: 'spread', selection: 'Lions -7' })).toBe(false);
  });

  it('parses totals and team sides', () => {
    expect(selectionFromPick({ betType: 'total', selection: 'Over 47.5' })).toBe('over');
    expect(selectionFromPick({
      betType: 'spread',
      selection: 'Detroit Lions -3.5',
      homeTeam: 'Detroit Lions',
      awayTeam: 'New York Giants',
    })).toBe('home');
  });

  it('matches props on market, player, and selection', () => {
    const rows: BetslipLinkRow[] = [{
      bookmaker_key: 'fanduel',
      bookmaker_title: 'FanDuel',
      market: 'player_pass_yds',
      selection: 'under',
      player: 'Jared Goff',
      point: 248.5,
      price: -113,
      link: 'https://sportsbook.fanduel.com/addToBetslip?marketId=1&selectionId=2',
      sid: '2',
      event_link: null,
      updated_at: null,
    }];
    expect(rowsForTarget(rows, {
      sport: 'nfl',
      gameId: '2026_16_NYG_DET',
      market: 'player_pass_yds',
      selection: 'under',
      player: 'jared goff',
    })).toHaveLength(1);
  });
});
