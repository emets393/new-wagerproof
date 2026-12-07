// Action Network public-betting splits for the agent payload.
//
// `action_public_splits_board` (CFB project) is the newest capture per game and
// market (spread / total / ml): % of tickets and % of money on each side plus the
// ticket count. Totals are stored with away = OVER and home = UNDER. Action keys
// games by its own id and short team names ("Heat", "W. Kentucky", "Texas
// A&M-CC"), so rows are matched to our games by team name within the slate date.
//
// The one public-betting read that has held up in our grading is NOT "fade the
// public": it is tickets-vs-money DIVERGENCE on a total — when the ticket
// majority and the money majority sit on opposite sides, the money side has been
// the better side (research/action-splits, CFB + NFL 2026; thin for basketball).
// So the payload states the two percentages per side and names the money side
// when they split, and the prompt tells the agent it is a tiebreaker, not a bet.
// See .claude/docs/agents/07_GAME_DATA_PAYLOADS.md ("public_betting").

import type { SupabaseClient } from '@supabase/supabase-js';

export interface PublicSplitRow {
  game_id: unknown;
  market: string;
  away: string;
  home: string;
  away_cons: number | null;
  home_cons: number | null;
  bets_away: number | null;
  bets_home: number | null;
  money_away: number | null;
  money_home: number | null;
  tickets: number | null;
  snap_ts: string | null;
  has_split: boolean | null;
}

// Below this many tickets a split is one or two bettors, not the public.
const MIN_TICKETS = 100;
// A ticket/money split needs this much daylight to count as a disagreement.
const DIVERGENCE_PTS = 15;

// Abbreviations Action uses that a prefix match cannot bridge.
const EXPAND: Record<string, string[]> = {
  st: ['state'], hou: ['houston'], e: ['east', 'eastern'], n: ['north', 'northern'], s: ['south', 'southern'],
  w: ['west', 'western'], se: ['southeast', 'southeastern'], ne: ['northeast', 'northeastern'],
  nw: ['northwest', 'northwestern'], sw: ['southwest', 'southwestern'], cc: ['corpus', 'christi'],
  fgcu: ['florida', 'gulf', 'coast'], ucf: ['central', 'florida'], usf: ['south', 'florida'], ul: ['louisiana'],
  nc: ['north', 'carolina'], sc: ['south', 'carolina'], va: ['virginia'], mt: ['middle', 'tennessee'], tenn: ['tennessee'],
  miss: ['mississippi'], ark: ['arkansas'], fla: ['florida'], ga: ['georgia'], wash: ['washington'], ill: ['illinois'],
  conn: ['connecticut'], mich: ['michigan'], wis: ['wisconsin'], minn: ['minnesota'], okla: ['oklahoma'], ala: ['alabama'],
  k: ['kansas'], tx: ['texas'], ut: ['utah'], lsu: ['lsu'], smu: ['smu'], tcu: ['tcu'], byu: ['byu'],
};

export function nameTokens(name: unknown): string[] {
  return String(name ?? '')
    .toLowerCase()
    .replace(/&/g, ' and ')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
    .split(/\s+/)
    .filter(Boolean);
}

/** Fraction of the SHORT (Action) name's tokens found in the long (ours) name:
 *  a token matches when it is a prefix of one of ours, or expands to tokens that
 *  all are. "Nets" → "Brooklyn Nets" = 1; "McNeese St" → "McNeese" = 0.5. */
export function nameScore(actionName: unknown, ourName: unknown): number {
  const a = nameTokens(actionName);
  const o = nameTokens(ourName);
  if (a.length === 0 || o.length === 0) return 0;
  const hit = (tok: string) => o.some((t) => t === tok || (tok.length >= 3 && t.startsWith(tok)));
  let matched = 0;
  for (const tok of a) {
    if (hit(tok)) { matched++; continue; }
    const exp = EXPAND[tok];
    if (exp && exp.some((e) => hit(e))) matched++;
  }
  return matched / a.length;
}

export interface MatchedSplit {
  rows: PublicSplitRow[];
  swapped: boolean; // Action lists our home team as away (neutral sites)
}

/** Match Action games (grouped by Action game_id) to our games by team names.
 *  Greedy best-score, one Action game per our game. Returns our game_id → rows. */
export function matchSplitsToGames(
  rows: PublicSplitRow[],
  games: { game_id: string; home_team: string; away_team: string }[],
): Map<string, MatchedSplit> {
  const byAction = new Map<string, PublicSplitRow[]>();
  for (const r of rows) {
    const k = String(r.game_id ?? `${r.away}@${r.home}`);
    if (!byAction.has(k)) byAction.set(k, []);
    byAction.get(k)!.push(r);
  }
  const cands: { ours: string; action: string; score: number; swapped: boolean }[] = [];
  for (const g of games) {
    for (const [k, rs] of byAction) {
      const { away, home } = rs[0];
      const straight = Math.min(nameScore(away, g.away_team), nameScore(home, g.home_team));
      const flipped = Math.min(nameScore(away, g.home_team), nameScore(home, g.away_team));
      const best = Math.max(straight, flipped);
      if (best >= 0.5) cands.push({ ours: g.game_id, action: k, score: best, swapped: flipped > straight });
    }
  }
  cands.sort((x, y) => y.score - x.score);
  const out = new Map<string, MatchedSplit>();
  const usedAction = new Set<string>();
  for (const c of cands) {
    if (out.has(c.ours) || usedAction.has(c.action)) continue;
    out.set(c.ours, { rows: byAction.get(c.action)!, swapped: c.swapped });
    usedAction.add(c.action);
  }
  return out;
}

const pct = (v: unknown) => (v == null || v === '' ? null : Math.round(Number(v)));

// A college total showing 90%+ of tickets on one side is the morning board before
// real handle arrives (96-99% over on a handful of bets), not public opinion.
const LOPSIDED_TICKETS = 90;

function sideRead(label: string, aName: string, bName: string, aTix: number | null, aMoney: number | null): string | null {
  if (aTix == null || aMoney == null) return null;
  const bTix = 100 - aTix, bMoney = 100 - aMoney;
  const tixSide = aTix > 50 ? aName : aTix < 50 ? bName : null;
  const moneySide = aMoney > 50 ? aName : aMoney < 50 ? bName : null;
  if (!tixSide || !moneySide) return null;
  const tixPct = tixSide === aName ? aTix : bTix;
  const moneyPct = moneySide === aName ? aMoney : bMoney;
  if (label === 'TOTAL' && tixPct >= LOPSIDED_TICKETS) {
    return `${label}: ${tixPct}% of tickets on ${tixSide} — a one-sided early board, not a public read; ignore until the split evens out`;
  }
  if (tixSide !== moneySide && Math.abs(aTix - aMoney) >= DIVERGENCE_PTS) {
    return label === 'TOTAL'
      ? `${label}: tickets lean ${tixSide} (${tixPct}%) but the money leans ${moneySide} (${moneyPct}%) — tickets and money DISAGREE; the money side (${moneySide}) has been the better side when they split`
      : `${label}: tickets lean ${tixSide} (${tixPct}%) but the money leans ${moneySide} (${moneyPct}%) — tickets and money disagree (informational: the graded divergence read is totals only)`;
  }
  return `${label}: tickets ${tixSide} ${tixPct}%, money ${moneySide} ${moneyPct}% — both on the same side (no divergence read)`;
}

/** The `public_betting` group for one game. Null when nothing usable matched. */
export function formatPublicBetting(
  match: MatchedSplit | undefined,
  homeTeam: string,
  awayTeam: string,
): Record<string, unknown> | null {
  if (!match) return null;
  const out: Record<string, unknown> = { source: 'Action Network (public tickets vs money)', tickets: null, as_of: null };
  const reads: string[] = [];
  let any = false;
  for (const r of match.rows) {
    const tickets = r.tickets == null ? null : Number(r.tickets);
    if (tickets != null && tickets < MIN_TICKETS) continue;
    const ba = pct(r.bets_away), bh = pct(r.bets_home), ma = pct(r.money_away), mh = pct(r.money_home);
    if (ba == null || ma == null) continue;
    // 0/100 splits are a feed artefact (one bettor, or an un-posted side), not the public.
    if (ba <= 0 || ba >= 100 || ma <= 0 || ma >= 100) continue;
    any = true;
    out.tickets = Math.max(Number(out.tickets ?? 0), tickets ?? 0) || null;
    if (r.snap_ts && (!out.as_of || String(r.snap_ts) > String(out.as_of))) out.as_of = r.snap_ts;
    if (r.market === 'total') {
      // Action stores totals as away = OVER, home = UNDER (orientation-free).
      out.total = {
        line: r.away_cons ?? r.home_cons ?? null,
        over_tickets_pct: ba, over_money_pct: ma,
        under_tickets_pct: bh ?? 100 - ba, under_money_pct: mh ?? 100 - ma,
      };
      const read = sideRead('TOTAL', 'OVER', 'UNDER', ba, ma);
      if (read) reads.push(read);
    } else {
      // Spread / moneyline: orient to OUR home/away (Action may list a neutral-site game the other way).
      const homeTix = match.swapped ? ba : bh, homeMoney = match.swapped ? ma : mh;
      const awayTix = match.swapped ? bh : ba, awayMoney = match.swapped ? mh : ma;
      const homeLine = match.swapped ? r.away_cons : r.home_cons;
      const block = {
        home_team: homeTeam, away_team: awayTeam,
        home_tickets_pct: homeTix, home_money_pct: homeMoney,
        away_tickets_pct: awayTix, away_money_pct: awayMoney,
        ...(r.market === 'spread' ? { home_line: homeLine } : {}),
      };
      if (r.market === 'spread') out.spread = block; else if (r.market === 'ml') out.moneyline = block;
      const read = sideRead(r.market === 'spread' ? 'SPREAD' : 'MONEYLINE', homeTeam, awayTeam, homeTix ?? null, homeMoney ?? null);
      if (read) reads.push(read);
    }
  }
  if (!any) return null;
  out.reads = reads;
  out.how_to_use = 'A tickets-vs-money split on the TOTAL is a tiebreaker toward the money side (graded 2026: CFB + NFL; basketball still thin). Agreement is not a signal, and never fade the public just because one side is popular.';
  return out;
}

/** Read the board for one sport + slate date and match it to the slate's games. */
export async function fetchPublicBettingByGame(
  cfbClient: SupabaseClient,
  sport: string,
  targetDate: string,
  games: { game_id: string; home_team: string; away_team: string }[],
): Promise<Map<string, Record<string, unknown> | null>> {
  const result = new Map<string, Record<string, unknown> | null>();
  if (games.length === 0) return result;
  try {
    const { data, error } = await cfbClient
      .from('action_public_splits_board')
      .select('game_id, market, away, home, away_cons, home_cons, bets_away, bets_home, money_away, money_home, tickets, snap_ts, has_split')
      .eq('sport', sport)
      .eq('slate_date', targetDate);
    if (error || !data) {
      console.warn(`[publicSplits] action_public_splits_board ${sport} fetch failed:`, error?.message || 'No data');
      return result;
    }
    const matched = matchSplitsToGames(data as unknown as PublicSplitRow[], games);
    for (const g of games) {
      result.set(g.game_id, formatPublicBetting(matched.get(g.game_id), g.home_team, g.away_team));
    }
    const hit = [...result.values()].filter(Boolean).length;
    console.log(`[publicSplits] ${sport} ${targetDate}: ${data.length} board rows → ${matched.size} games matched, ${hit} with usable splits (of ${games.length})`);
  } catch (error) {
    console.warn(`[publicSplits] ${sport} threw:`, (error as Error).message);
  }
  return result;
}
