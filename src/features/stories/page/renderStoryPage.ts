import { esc, initials, logoUrl, MARKET_LABEL, num, shortName } from './storyFormat';
import { renderBroadcast } from './storyBroadcast';
import { BROADCAST_STYLE } from './storyBroadcastStyle';
import { STORY_LOGO } from './storyLogo';
export { esc, logoUrl } from './storyFormat';

// Edge Stories — the story page.
//
// One pure function turns what `get_story` returns into a complete HTML page.
// A single responsive article for the apps and website. No React or client
// scripts, so the function stays small and the output is easy to test.
//
// The writer supplies sentences only. Every number, chart and list here is
// drawn from the story's fact sheet, so the page cannot disagree with the data.
// See .claude/docs/36_edge_stories.md.

export interface StoryTeam { name?: string | null; abbr?: string | null; logo?: string | null }
export interface StoryPick {
  sport?: string | null;
  starts_at?: string | null;
  venue?: { name?: string; location?: string } | null;
  matchup?: string | null;
  away?: StoryTeam | null;
  home?: StoryTeam | null;
  market?: string | null;
  side?: string | null;
  line?: number | null;
  price?: number | null;
  period?: string | null;
  player?: string | null;
  prop_market?: string | null;
  title?: string | null;
}
type Facts = Record<string, any>;
export interface StoryReason { kind?: string; text?: string; agrees?: boolean }
export interface StorySubject {
  label?: string | null;
  game?: string | null;
  sport?: string | null;
  starts_at?: string | null;
  reasons?: StoryReason[] | null;
  facts?: Facts | null;
}
export interface StoryBlock {
  type: string;
  paragraphs?: string[];
  sections?: { heading: string; paragraphs: string[] }[];
}
export interface StoryPayload {
  id: string;
  situation?: string | null;
  title?: string | null;
  published_at?: string | null;
  teaser?: string | null;
  has_picks?: boolean;
  picks?: StoryPick[] | null;
  picks_locked?: boolean;
  blocks?: StoryBlock[] | null;
  facts?: { situation?: string; subjects?: StorySubject[] } | null;
}
export interface RenderOptions {
  /** The page's own public address, for the canonical link and sharing. */
  url: string;
}

const GREEN = '#22C55E';
const SITUATIONS: Record<string, { label: string; color: string }> = {
  agent_consensus: { label: 'AGENT CONSENSUS', color: '#A855F7' },
  hot_agent_combo: { label: 'HOT AGENTS', color: '#A855F7' },
  agents_model: { label: 'AGENTS + MODEL', color: '#A855F7' },
  top_agent: { label: 'TOP AGENT', color: '#A855F7' },
  agent_fade: { label: 'AGENT FADE', color: '#F59E0B' },
  hot_signal: { label: 'HOT SIGNAL', color: GREEN },
  team_spot: { label: 'TEAM SPOT', color: '#60A5FA' },
  team_streak: { label: 'STREAK', color: GREEN },
  sharp_split: { label: 'SHARP MONEY', color: '#F59E0B' },
  prop_streak: { label: 'PLAYER STREAK', color: GREEN },
  prop_context: { label: 'MATCHUP EDGE', color: GREEN },
  ncaab_matchup: { label: 'MATCHUP EDGE', color: GREEN },
  ref_lean: { label: 'REFEREE', color: '#F59E0B' },
  weather: { label: 'WEATHER', color: '#60A5FA' },
  birthday: { label: 'BIRTHDAY', color: '#F472B6' },
  star_out: { label: 'STAR OUT', color: '#EF4444' },
  book_gap: { label: 'BOOK GAP', color: '#F59E0B' },
  stacked: { label: 'STACKED EDGE', color: GREEN },
  recap: { label: 'RESULTS', color: GREEN },
};

const plural = (n: number, word: string) => `${word}${n === 1 ? '' : 's'}`;

/** The owner's rule: a record is only ever shown when it is a winning one. */
const winning = (w: unknown, l: unknown): boolean => num(w) !== null && num(l) !== null && (w as number) > (l as number);

/** "61-48 (56.0%) in 2026-27" → [61, 48]. */
export function parseRecord(text: unknown): [number, number] | null {
  const m = /^\s*([\d,]+)-([\d,]+)/.exec(String(text ?? ''));
  return m ? [Number(m[1].replace(/,/g, '')), Number(m[2].replace(/,/g, ''))] : null;
}

// ---------------------------------------------------------------- building blocks

const card = (inner: string) => `<section class="card">${inner}</section>`;
const kicker = (text: string) => `<div class="kicker">${esc(text)}</div>`;
const para = (text: unknown) => (text ? `<p class="body">${esc(text)}</p>` : '');
function big(value: unknown, text: string, sub?: string | null, color = GREEN): string {
  return `<div class="big"><span class="num" style="color:${color}">${esc(value)}</span><span class="txt">${esc(text)}</span></div>${sub ? `<p class="sub">${esc(sub)}</p>` : ''}`;
}

function badge(sport: unknown, team: StoryTeam | null | undefined, size: number): string {
  const url = logoUrl(sport, team);
  const inner = url
    ? `<img src="${esc(url)}" alt="${esc(team?.name ?? '')} logo" width="${Math.round(size * 0.78)}" height="${Math.round(size * 0.78)}">`
    : `<span style="font-size:${Math.round(size * 0.3)}px">${esc(team?.abbr?.toUpperCase() || initials(team?.name))}</span>`;
  return `<span class="badge" style="width:${size}px;height:${size}px">${inner}</span>`;
}

function face(url: unknown, name: unknown, size = 60): string {
  const inner = url
    ? `<img src="${esc(url)}" alt="${esc(name)}" width="${size}" height="${size}">`
    : `<span>${esc(initials(name))}</span>`;
  return `<span class="face" style="width:${size}px;height:${size}px">${inner}</span>`;
}

function when(iso: unknown): string {
  const date = iso ? new Date(String(iso)) : null;
  if (!date || Number.isNaN(date.getTime())) return '';
  const text = new Intl.DateTimeFormat('en-US', {
    timeZone: 'America/New_York', weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit',
  }).format(date);
  return `${text} ET`;
}

// ---------------------------------------------------------------- graphics, one per trigger

/** A row of squares: one green per win, one grey per loss. */
function tally(wins: number, losses: number): string {
  if (wins + losses > 24) return '';
  const cell = (on: boolean) => `<span class="tile ${on ? 'on' : ''}"></span>`;
  return `<div class="tally" role="img" aria-label="${wins} wins, ${losses} losses">${cell(true).repeat(wins)}${cell(false).repeat(losses)}</div>`;
}

const pct = (wins: number, losses: number) => `${Math.round((wins / (wins + losses)) * 100)}%`;
const recordText = (wins: number, losses: number) => `${wins.toLocaleString('en-US')}-${losses.toLocaleString('en-US')}`;

/**
 * The headline for a record is always its win percentage: "55%" reads at a
 * glance where "1,668-1,341" (or even "53-35") makes the reader do the sum.
 * The record itself is always printed right under it.
 */
function recordBig(wins: number, losses: number, text: string, sub?: string | null): string {
  return big(pct(wins, losses), `win rate ${text}`, [`Record: ${recordText(wins, losses)}.`, sub].filter(Boolean).join(' '));
}

/** One record in a side-by-side row: label, win percentage, the record under it. */
function statCell(label: string, wins: number, losses: number): string {
  return `<div class="stat"><div class="kicker">${esc(label)}</div><div class="num">${pct(wins, losses)}</div><div class="cap">${recordText(wins, losses)} record</div></div>`;
}

function recordCard(title: string, wins: unknown, losses: unknown, text: string): string {
  return winning(wins, losses) ? card(kicker(title) + recordBig(wins as number, losses as number, text) + tally(wins as number, losses as number)) : '';
}

const CARD_OPEN = '<section class="card">';
/**
 * Everything about one trigger goes in ONE card, split by hairlines, so a
 * record can only be read as belonging to the signal named at the top of it.
 * Separate cards left readers guessing which signal a number described.
 */
function group(cards: string[]): string {
  const parts = cards.filter(Boolean).map((c) => (c.startsWith(CARD_OPEN) ? c.slice(CARD_OPEN.length, -'</section>'.length) : c));
  return parts.length ? card(parts.map((x) => `<div class="part">${x}</div>`).join('')) : '';
}

function agentConsensus(f: Facts, countShown = false): string[] {
  return [
    countShown ? '' : card(kicker('The agents') + big(f.agents_on_side, 'agents are on this pick',
      f.agreement_pct === 100 ? 'Every agent betting this market took the same side.' : null)),
    recordCard('How picks like this have done', f.record_wins, f.record_losses, `over the last ${f.record_days} days`),
  ];
}

function hotAgentCombo(f: Facts): string[] {
  const rows = (f.agents ?? []).map((a: Facts) => {
    const rec = parseRecord(a.last7);
    return `<div class="row"><span class="dot"></span><span class="grow">${esc(a.agent_name)}</span>${rec && rec[0] > rec[1] ? `<span class="pill">${esc(a.last7)} last 7 days</span>` : ''}</div>`;
  }).join('');
  return [
    card(kicker('Hot agents') + big(f.hot_agents, 'hot agents are on this pick') + rows),
    recordCard('When hot agents agree', f.record_wins, f.record_losses, `over the last ${f.record_days} days`),
  ];
}

function agentsModel(f: Facts): string[] {
  const model = (f.models ?? [])[0];
  return [
    card(kicker('Agents and the model') + big(f.agents_on_side, 'agents are on this pick, and so is our model')),
    model ? card(kicker('What the model sees') + `<div class="strong">${esc(model.signal_name)}</div>` + para(model.trigger)) : '',
    recordCard('When agents and the model agree', f.record_wins, f.record_losses, `over the last ${f.record_days} days`),
  ];
}

function agentFade(f: Facts): string[] {
  const signal = (f.signals ?? [])[0];
  return [
    card(kicker('The agents') + big(f.agents_on_side, `agents are on ${f.agents_pick}`, 'A signal points the other way.', '#F59E0B')),
    signal ? card(kicker('The signal says the opposite') + `<div class="strong">${esc(signal.signal_name)}</div>` + para(signal.trigger)) : '',
    recordCard('Going against the agents here', f.record_wins, f.record_losses, `over the last ${f.record_days} days`),
  ];
}

/**
 * A signal as the page draws it: `head` is everything true of the signal itself
 * (name, definition, records) and is drawn ONCE per story; `why` is the line about
 * one game, and rides with that game in the signal's list of plays.
 */
interface Signal { key: string; head: string[]; why: string; pick?: StoryPick }

function hotSignal(f: Facts): Signal[] {
  if (!f.signal_name) return [];
  const last = String(f.last10 ?? '');
  const lastWins = [...last].filter((c) => c === 'W').length;
  const dots = lastWins > last.length - lastWins
    ? `<div class="kicker" style="margin-top:4px">Last ${last.length} this season</div><div class="dots" role="img" aria-label="${lastWins} of the last ${last.length} won">${[...last].map((c) => `<span class="res ${c === 'W' ? 'w' : ''}">${c === 'W' ? 'W' : 'L'}</span>`).join('')}</div>`
    : '';
  const cells = [
    winning(f.season_wins, f.season_losses) ? statCell('This season', Number(f.season_wins), Number(f.season_losses)) : '',
    winning(f.backtest_wins, f.backtest_losses) ? statCell('Past seasons', Number(f.backtest_wins), Number(f.backtest_losses)) : '',
  ].filter(Boolean);
  return [{
    key: `signal:${f.signal_key ?? f.signal_name}`,
    head: [
      card(kicker('The signal') + `<div class="strong">${esc(f.signal_name)}</div>` + para(f.one_liner)),
      cells.length ? card(kicker('How this signal has done') + `<div class="stats">${cells.join('')}</div>` + dots) : '',
    ],
    why: String(f.trigger ?? ''),
    pick: f.pick,
  }];
}

const SPOT_WORDS: Record<string, string> = {
  is_dog: 'as an underdog', is_fav: 'as a favorite', is_home_fav: 'as a home favorite', is_home_dog: 'as a home underdog',
  is_away_fav: 'as a road favorite', is_away_dog: 'as a road underdog', is_home: 'at home', is_away: 'on the road',
  is_after_win: 'after a win', is_after_loss: 'after a loss', one_day_off: 'on one day of rest',
  equal_rest: 'when both teams have the same rest', rest_disadvantage: 'with less rest than the opponent',
  rest_advantage: 'with more rest than the opponent', back_to_back: 'on the second night of a back-to-back',
};

function teamSpot(f: Facts): string[] {
  const parts = String(f.record ?? '').split('-').map(Number);
  if (parts.length < 2 || parts.some(Number.isNaN)) return [];
  // An over/under record is stored overs first; read it from the side being bet.
  const [wins, losses] = f.direction === 'under' ? [parts[1], parts[0]] : [parts[0], parts[1]];
  if (wins <= losses) return [];
  const spot = SPOT_WORDS[f.spot] ?? String(f.spot ?? '').replace(/^is_/, 'as ').replace(/_/g, ' ');
  const text = f.kind === 'ats' ? `against the spread ${spot}`
    : f.kind === 'ou' ? `to the ${f.direction} ${spot}`
    : `${spot}`;
  return [card(kicker(`${f.team} this season`) + recordBig(wins, losses, text) + tally(wins, losses))];
}

function teamStreak(f: Facts): string[] {
  const good = f.direction === 'W' || f.direction === 'over' || f.direction === 'O';
  const noun = f.kind === 'ats' ? (good ? 'straight covers' : 'straight non-covers')
    : f.kind === 'ou' ? `straight ${good ? 'overs' : 'unders'}`
    : good ? 'straight wins' : 'straight losses';
  const games = (f.recent_games ?? []).slice(0, 8).map((g: Facts) =>
    `<div class="game ${g.result === 'W' ? 'w' : ''}"><span class="opp">${esc(g.opp)}</span><span class="score">${esc(g.team_pts)}-${esc(g.opp_pts)}</span><span class="res-letter">${esc(g.result)}</span></div>`).join('');
  return [
    card(kicker(`${f.team}`) + big(f.streak, noun, null, good ? GREEN : '#EF4444')),
    games ? card(kicker('Most recent games') + `<div class="games">${games}</div>`) : '',
  ];
}

function sharpSplit(f: Facts): string[] {
  const pct = num(f.money_pct_on_money_side);
  if (pct === null) return [];
  // A moneyline "move" is in cents of odds, not points, so it is not drawn.
  const move = f.market === 'spread' || f.market === 'total' ? Math.abs(num(f.move) ?? 0) : 0;
  return [
    card(kicker('The money') + big(`${pct}%`, `of the money is on ${f.money_side}`,
      f.public_side ? `Most bets are on ${f.public_side}. The big money is not.` : null)
      + `<div class="meter" role="img" aria-label="${pct}% of the money"><span style="width:${Math.min(100, pct)}%"></span></div>`),
    move ? card(kicker('The line') + big(`${move} ${plural(move, 'point')}`, 'the line has moved since it opened')) : '',
  ];
}

// Colour each game against tonight's number (the dashed line) rather
// than the line that game had, so a green bar always clears the marker.
function propStreak(f: Facts): string[] {
  // NFL rows carry the stat as `actual`, the NBA board as `value`.
  const line = num(f.line);
  const games: Facts[] = (f.recent_games ?? []).map((g: Facts) => ({
    ...g, actual: num(g.actual ?? g.value), line: line ?? g.line,
  })).filter((g: Facts) => g.actual !== null);
  const under = f.direction === 'under';
  const hit = (g: Facts) => (under ? g.actual < g.line : g.actual > g.line);
  const hits = games.filter(hit).length;
  const historical = num(f.hits_last10);
  const direction = under ? 'under' : 'over';
  const top = Math.max(1, ...games.map((g) => Math.max(Number(g.actual) || 0, Number(g.line) || 0)));
  const bars = games.map((g) => {
    const h = Math.max(4, Math.round(((Number(g.actual) || 0) / top) * 96));
    return `<div class="bar"><span class="val ${hit(g) ? '' : 'miss'}">${esc(g.actual)}</span><span class="fill ${hit(g) ? 'on' : ''}" style="height:${h}px"></span><span class="opp">${esc(g.opp)}</span></div>`;
  }).join('');
  const marker = line !== null ? `<span class="line" style="bottom:${18 + Math.round((line / top) * 96)}px"><em>${esc(line)}</em></span>` : '';
  const label = String(f.market ?? '').replace(/^player_/, '').replace(/_/g, ' ');
  return [
    historical !== null ? card(kicker('Previous lines') + big(`${historical} of ${f.recent_games?.length || 10}`, `${direction} the line posted for each game`)) : '',
    games.length ? card(kicker(`${label}, last ${games.length} games`) +
      (line !== null ? big(`${hits} of ${games.length}`, `${direction} today’s line of ${line}`) : '') +
      `<div class="bars" role="img" aria-label="${esc(label)} in each of the last ${games.length} games against the line">${bars}${marker}</div>`) : '',
  ];
}

const POSITION: Record<string, string> = { G: 'guards', F: 'forwards', C: 'centers' };
const ordinal = (n: number) => `${n}${n % 100 >= 11 && n % 100 <= 13 ? 'th' : ['th', 'st', 'nd', 'rd'][n % 10] ?? 'th'}`;
const REST: Record<string, string> = {
  '0': 'on the second night of a back-to-back', '1': 'on one day of rest',
  '2': 'on two days of rest', '3': 'on three or more days of rest',
};

// One card per piece of context behind a stacked prop story, in the order a
// reader cares: the defense first, then the player's own history.
// See scripts/sql/nba_prop_context.sql for what makes a piece count.
function propContext(f: Facts): string[] {
  const pieces: Facts[] = Array.isArray(f.pieces) ? f.pieces : [];
  const opp = String(f.opponent ?? 'this team');
  const stat = String(f.market_label ?? '').toLowerCase() || 'this stat';
  const group = POSITION[String(f.position ?? '')] ?? 'players at his position';
  const went = f.direction === 'under' ? 'under' : 'over';
  const of = (x: Facts) => `${x.hits} of ${x.games}`;
  const order = ['position_allowed', 'position_line', 'scorer_rank_line', 'vs_opponent', 'rest', 'venue', 'weekday', 'flag'];
  const cards = [...pieces]
    .sort((a, b) => order.indexOf(a.piece) - order.indexOf(b.piece))
    .map((x) => {
      switch (x.piece) {
        case 'position_allowed': {
          const rank = num(x.rank), teams = num(x.teams) ?? 30;
          if (rank === null) return '';
          const soft = went === 'over';
          const place = soft ? rank : teams - rank + 1;
          return card(kicker(`${opp} against ${group}`)
            + big(place === 1 ? (soft ? 'Most' : 'Fewest') : ordinal(place),
              `${place === 1 ? '' : soft ? 'most ' : 'fewest '}${stat} allowed to ${group} in the league`,
              num(x.allowed) !== null ? `${x.allowed} a game. The league average is ${x.league_avg}.` : null));
        }
        case 'position_line':
          return card(kicker(`${group} against ${opp}`)
            + big(of(x), `${group} went ${went} their ${stat} line against ${opp} this season`));
        case 'scorer_rank_line': {
          const r = num(x.scorer_rank) ?? 3;
          const who = r === 1 ? 'top scorers' : r === 2 ? 'second scorers' : 'role players';
          return card(kicker(`${who} against ${opp}`)
            + big(of(x), `${who} went ${went} their ${stat} line against ${opp} this season`));
        }
        case 'vs_opponent':
          return card(kicker(`Against ${opp}`) + big(of(x), `${went} tonight's number against ${opp}`,
            num(x.avg) !== null ? `He averages ${x.avg} against them.` : null));
        case 'rest':
          return card(kicker('Rest') + big(of(x), `${went} tonight's number ${REST[String(x.spot)] ?? 'on this rest'}`));
        case 'venue':
          return card(kicker(x.spot === 'home' ? 'At home' : 'On the road')
            + big(of(x), `${went} tonight's number ${x.spot === 'home' ? 'at home' : 'on the road'}`));
        case 'weekday':
          return card(kicker(`${x.spot}s`) + big(of(x), `${went} tonight's number on ${x.spot}s`));
        case 'flag':
          return winning(x.wins, x.losses)
            ? recordCard('Signal', x.wins, x.losses, 'this signal on player props this season') : '';
        default:
          return '';
      }
    });
  const gap: Facts | null = f.book_gap ?? null;
  const best = gap && num(gap.line) !== null
    ? card(kicker('Best number') + big(gap.line, `${went} ${gap.line} at ${gap.book}`, `Most books have ${gap.consensus_line}.`))
    : '';
  // The last-ten chart is the same picture a streak story uses.
  return [...cards, best, propStreak(f)[1] ?? ''];
}

const NCAAB_COMBO: Record<string, string> = {
  cold_vs_top25: 'Cold team, top-25 opponent', skid_short_bench: 'Losing streak, short bench',
  skid_experienced: 'Losing streak, veteran roster', h1_dog_soft_boards: 'Big underdog, first half',
  h1_under_cold_low3: 'Cold team against few threes', h1_under_low3_tight: 'Few threes, tight line',
  h1_under_cold_young: 'Cold young team', h1_under_neutral_bad_d: 'Neutral site, weak defense',
  h1_over_top25_cold: 'Top-25 team running cold',
};

// College basketball: one card per situation x KenPom combo behind the bet.
// The headline is the combo's long-run record from the side being bet; the
// line under it says why THIS team is in the spot. This season's record is
// added only when it is a winning one. See scripts/sql/ncaab_matchup_edge.sql.
function ncaabMatchup(f: Facts): Signal[] {
  const pieces: Facts[] = Array.isArray(f.pieces) ? f.pieces : [];
  return pieces.flatMap((x): Signal[] => {
    const w = num(x.hist_wins), l = num(x.hist_losses);
    if (w === null || l === null || !winning(w, l)) return [];
    const d: Facts = x.detail ?? {};
    const miss = num(d.ats_l5) !== null ? Math.abs(Number(d.ats_l5)) : null;
    const cold = miss !== null ? `${x.team} have missed the spread by ${miss} points a game over their last 5.` : '';
    const why: Record<string, string> = {
      cold_vs_top25: `${cold} ${x.opp} are No. ${d.opp_kp_rank} in KenPom.`,
      skid_short_bench: `${x.team} have lost ${d.lose_streak} straight.`,
      skid_experienced: `${x.team} have lost ${d.lose_streak} straight.`,
      h1_dog_soft_boards: `${x.opp} are in the bottom quarter of the country in offensive rebounding.`,
      h1_under_cold_low3: `${cold} ${x.opp} are in the bottom quarter of the country in three-point attempts.`,
      h1_under_low3_tight: `${x.team} are in the bottom quarter of the country in three-point attempts.`,
      h1_under_cold_young: `${cold} They are one of the youngest teams in the country.`,
      h1_under_neutral_bad_d: `${x.team} have a bottom-fifth KenPom defense.`,
      h1_over_top25_cold: `${x.team} are No. ${d.kp_rank} in KenPom. ${cold}`,
    };
    const sw = num(x.season_wins), sl = num(x.season_losses);
    const cells = [
      sw !== null && sl !== null && winning(sw, sl) ? statCell('This season', sw, sl) : '',
      statCell(`Since ${x.hist_since}`, w, l),
    ].filter(Boolean);
    return [{
      key: `cbb:${x.key}`,
      head: [
        card(kicker('The matchup edge') + `<div class="strong">${esc(NCAAB_COMBO[String(x.key)] ?? 'Matchup edge')}</div>` + (x.card_text ? para(`Tracks results ${x.card_text}.`) : '')),
        card(kicker('How this spot has done') + `<div class="stats">${cells.join('')}</div>`),
      ],
      why: (why[String(x.key)] ?? '').trim(),
      pick: f.pick,
    }];
  });
}

function refLean(f: Facts): string[] {
  const over = num(f.over_pct);
  if (over === null) return [];
  const under = f.direction === 'under';
  const pct = Math.round((under ? 1 - over : over) * 100);
  const crew: string[] = f.crew ?? [];
  return [
    card(kicker('The referee') + `<div class="strong">${esc(f.referee)}</div>` + big(`${pct}%`, `of his games go ${under ? 'under' : 'over'}`)
      + `<div class="gauge" role="img" aria-label="${pct}% ${under ? 'under' : 'over'}"><span class="mid"></span><span class="pin" style="left:${pct}%"></span></div><div class="gauge-labels"><span>Even</span><span>Always ${under ? 'under' : 'over'}</span></div>`),
    crew.length ? card(kicker("Tonight's crew") + crew.map((n) => `<div class="row"><span class="dot"></span><span class="grow">${esc(n)}</span></div>`).join('')) : '',
  ];
}

function weather(f: Facts): string[] {
  const wind = num(f.wind_mph);
  if (wind === null) return [];
  const temp = num(f.temp_f);
  const band = wind < 10 ? 0 : wind < 15 ? 1 : wind < 20 ? 2 : 3;
  const bands = ['Calm', 'Breezy', 'Windy', 'Strong'];
  const yard = Array.from({ length: 9 }, (_, i) => `<line x1="${54.6 + i * 26.6}" y1="0" x2="${54.6 + i * 26.6}" y2="150" stroke="rgba(255,255,255,0.13)"/>`).join('');
  const gust = (cls: string, d: string, o: number, w: number) => `<path class="gust ${cls}" d="${d}" fill="none" stroke="#BFDBFE" stroke-opacity="${o}" stroke-width="${w}" stroke-linecap="round" stroke-dasharray="46 34"/>`;
  return [card(
    kicker('At kickoff')
    + `<div class="big spread"><span><span class="num" style="color:#60A5FA">${Math.round(wind)}</span><span class="txt">mph wind</span></span>${temp !== null ? `<span class="temp">${Math.round(temp)}°F</span>` : ''}</div>`
    + `<svg class="field" role="img" aria-label="Football field with wind blowing across it" viewBox="0 0 322 150"><rect width="322" height="150" fill="#0E2A1A"/><rect width="28" height="150" fill="#13402A"/><rect x="294" width="28" height="150" fill="#13402A"/>${yard}<line x1="161" y1="0" x2="161" y2="150" stroke="rgba(255,255,255,0.3)" stroke-width="1.5"/><path d="M10 62v26M10 75h8M312 62v26M312 75h-8" stroke="#FACC15" stroke-width="2.5" stroke-linecap="round" fill="none"/>`
    + gust('g1', 'M-20 26 C 50 10, 110 44, 180 24 S 290 14, 350 30', 0.85, 2)
    + gust('g2', 'M-30 58 C 40 44, 120 76, 200 54 S 300 46, 350 60', 0.95, 2.5)
    + gust('g3', 'M-10 92 C 70 78, 130 108, 210 88 S 300 80, 350 94', 0.85, 2)
    + gust('g1', 'M-40 124 C 30 110, 120 138, 190 120 S 290 112, 350 126', 0.6, 1.5)
    + `</svg><div class="bands">${bands.map((b, i) => `<span class="${i === band ? 'on' : ''}"><i></i>${b}</span>`).join('')}</div>`,
  )];
}

function birthday(f: Facts): string[] {
  const age = num(f.turning_age);
  const props: Facts[] = (f.props ?? []).slice(0, 4);
  return [
    age !== null ? card(kicker('Birthday game') + big(age, `${f.player ?? 'He'} turns ${age} today`, null, '#F472B6')) : '',
    props.length ? card(kicker("Today's numbers") + props.map((p) => `<div class="row"><span class="grow">${esc(p.label ?? p.market)}</span><span class="pill">${esc(p.line)}</span></div>`).join('')) : '',
  ];
}

/** The graphics for a subject, one list per trigger (a stacked game has several). */
function triggerGroups(situation: string | null | undefined, f: Facts, consensusInTicket = false): string[][] {
  // The strip took the count. Keep the historical record with the other evidence.
  if (consensusInTicket) return [agentConsensus(f, true).filter(Boolean)];
  if (situation !== 'stacked') return [graphics(situation, f).filter(Boolean)].filter((g) => g.length);
  const angles: Facts[] = f.angles ?? [];
  const hasConsensus = angles.some((a) => a.situation === 'agent_consensus');
  return angles.map((a) => {
    const drawn = graphics(a.situation, a.facts ?? {});
    // "28 agents are on this pick" once is enough: the consensus card already says it.
    return (a.situation === 'agents_model' && hasConsensus ? drawn.slice(1) : drawn).filter(Boolean);
  }).filter((g) => g.length);
}

/** The signals behind a subject. These are drawn once per story, not once per play. */
function signalsOf(situation: string | null | undefined, f: Facts): Signal[] {
  if (situation === 'hot_signal') return hotSignal(f);
  if (situation === 'ncaab_matchup') return ncaabMatchup(f);
  if (situation === 'stacked') return (f.angles ?? []).flatMap((a: Facts) => signalsOf(a.situation, a.facts ?? {}));
  return [];
}

function graphics(situation: string | null | undefined, f: Facts): string[] {
  switch (situation) {
    case 'agent_consensus': case 'top_agent': return agentConsensus(f);
    case 'hot_agent_combo': return hotAgentCombo(f);
    case 'agents_model': return agentsModel(f);
    case 'agent_fade': return agentFade(f);
    case 'team_spot': return teamSpot(f);
    case 'team_streak': return teamStreak(f);
    case 'sharp_split': return sharpSplit(f);
    case 'prop_streak': return propStreak(f);
    case 'prop_context': return propContext(f);
    case 'ref_lean': return refLean(f);
    case 'weather': return weather(f);
    case 'birthday': return birthday(f);
    // star_out and book_gap have no graphic yet: the header, reasons and read still render.
    default: return [];
  }
}

// ---------------------------------------------------------------- page assembly

// A recap: how the picks WagerProof already gave out finished. One list, every
// pick with its result and the final. The big record only when the day was a
// winning one (the owner's rule); the list itself always shows every result.
function recapCards(subjects: StorySubject[]): string[] {
  const rows = subjects.map((s) => s.facts ?? {}).filter((f) => f.graded_pick?.title);
  if (!rows.length) return [];
  const rec: Facts = rows[0].record ?? {};
  const mark: Record<string, [string, string]> = {
    win: ['#22C55E', '<path d="M5 12.5l4.5 4.5L19 7.5"/>'], loss: ['#EF4444', '<path d="M6 6l12 12M18 6L6 18"/>'],
    push: ['#A1A1AA', '<path d="M6 12h12"/>'], pending: ['#A1A1AA', '<circle cx="12" cy="12" r="7"/>'],
  };
  const word: Record<string, string> = { win: 'Won', loss: 'Lost', push: 'Push', pending: 'Not final' };
  const list = rows.map((f) => {
    const r = String(f.result ?? 'pending');
    const [color, path] = mark[r] ?? mark.pending;
    const icon = `<svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="${color}" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round">${path}</svg>`;
    const final = f.final_text ? `<div class="sub">${esc(f.final_text)}</div>` : '';
    return `<div class="row top">${icon}<span class="grow">${esc(f.graded_pick.title)}${final}</span><span style="color:${color}">${word[r] ?? word.pending}</span></div>`;
  }).join('');
  const record = winning(rec.wins, rec.losses)
    // One day of results reads as a record ("3-1"); a percentage of four picks says less.
    ? card(kicker('The record') + big(`${rec.wins}-${rec.losses}`, `on ${rec.wins + rec.losses} ${plural(rec.wins + rec.losses, 'pick')}`) + tally(rec.wins, rec.losses)) : '';
  return [record, card(kicker('How every pick finished') + list)];
}

// A stacked story keeps the pick and the certainty of its start time together on an angle.
function matchupFacts(subject?: StorySubject): Facts {
  const f = subject?.facts ?? {};
  return f.pick ? f : (f.angles ?? []).find((a: Facts) => a.facts?.pick)?.facts ?? f;
}

/**
 * Every bet a subject carries. A stacked game has one per angle (a first-half
 * spread, a moneyline, a total), and the same bet usually shows up on several
 * angles, so they are de-duplicated by title.
 */
function picksOf(subject?: StorySubject): StoryPick[] {
  const f = subject?.facts ?? {};
  const all: StoryPick[] = f.pick ? [f.pick] : (f.angles ?? []).map((a: Facts) => a.facts?.pick).filter(Boolean);
  const seen = new Set<string>();
  return all.filter((p) => p?.title && !seen.has(p.title) && seen.add(p.title));
}

const playBox = (pick: StoryPick) => {
  const title = pick.title ?? '';
  // The title already carries the odds on the bets that must show them.
  const price = num(pick.price) !== null && !/\([+\-−]?\d{3,}\)/.test(title)
    ? `<span class="price">${(pick.price as number) > 0 ? '+' : '−'}${Math.abs(pick.price as number)}</span>` : '';
  return `<div class="play"><div><div class="kicker green">${pick.market === 'prop' ? 'Player prop' : 'The play'}</div><div class="pick">${esc(title)}</div></div>${price}</div>`;
};

const teamsRow = (sport: unknown, pick: StoryPick, size: number, fallback: string) => (pick.away?.name && pick.home?.name
  ? `${badge(sport, pick.away, size)}<span>${esc(shortName(sport, pick.away, true))}</span><span class="at">at</span>${badge(sport, pick.home, size)}<span>${esc(shortName(sport, pick.home, true))}</span>`
  : esc(fallback));

/**
 * The picks, above the article. A reader who only wants the bet gets it before
 * a word of the column: every game with every bet on it, in story order.
 * `skipFirst` is set when the broadcast ticket above already shows the lead bet.
 */
function picksOnTop(subjects: StorySubject[], skipFirst: boolean): string {
  let skip = skipFirst;
  const games = subjects.map((subject) => {
    const picks = picksOf(subject).filter(() => (skip ? (skip = false) : true));
    if (!picks.length) return '';
    const first = picks[0];
    const row = teamsRow(first.sport ?? subject.sport, first, 22, subject.game ?? first.matchup ?? subject.label ?? '');
    return `<div class="match"><div class="teams small">${row}</div>${picks.map((p) => `<div class="pick">${esc(p.title)}</div>`).join('')}</div>`;
  }).filter(Boolean);
  if (!games.length) return '';
  const count = games.join('').split('<div class="pick">').length - 1;
  const label = skipFirst ? (count === 1 ? 'One more pick in this story' : `${count} more picks in this story`) : count === 1 ? 'The pick' : `The picks (${count})`;
  return `<div class="data top">${card(`<div class="kicker green">${label}</div><div class="matches">${games.join('')}</div>`)}</div>`;
}

function subjectHeader(subject: StorySubject, showPlay: boolean): string {
  const f = subject.facts ?? {};
  const picks = picksOf(subject);
  const pick: StoryPick = matchupFacts(subject).pick ?? {};
  const sport = pick.sport ?? subject.sport;
  const player = pick.player ?? (f.player && (f.headshot_url || pick.market === 'prop') ? f.player : null);
  const teams = pick.away?.name && pick.home?.name
    ? `${badge(sport, pick.away, player ? 22 : 34)}<span>${esc(shortName(sport, pick.away, true))}</span><span class="at">at</span>${badge(sport, pick.home, player ? 22 : 34)}<span>${esc(shortName(sport, pick.home, true))}</span>`
    : esc(subject.game ?? pick.matchup ?? subject.label ?? '');
  const head = player
    ? `<div class="who">${face(f.headshot_url, player)}<div><div class="name">${esc(player)}</div><div class="teams small">${teams}</div></div></div>`
    : `<div class="teams">${teams}</div>`;
  const marketName = pick.market ? (MARKET_LABEL[pick.market] ?? pick.market) : '';
  // One market under the matchup only when the game has one bet; a game with
  // several bets lists each of them instead of naming just the first.
  const market = marketName && picks.length <= 1
    ? `<div class="sub">${esc(pick.period === 'h1' ? `First-half ${marketName.toLowerCase()}` : marketName)}</div>` : '';
  const play = showPlay ? picks.map(playBox).join('') : '';
  return card(head + market + play);
}

/** One play in a signal's list: the matchup, the bet, and why the signal fires in that game. */
function playRow(subject: StorySubject, signal: Signal, showPlay: boolean): string {
  const pick: StoryPick = signal.pick ?? matchupFacts(subject).pick ?? {};
  const sport = pick.sport ?? subject.sport;
  const teams = pick.away?.name && pick.home?.name
    ? `${badge(sport, pick.away, 22)}<span>${esc(shortName(sport, pick.away, true))}</span><span class="at">at</span>${badge(sport, pick.home, 22)}<span>${esc(shortName(sport, pick.home, true))}</span>`
    : esc(subject.game ?? pick.matchup ?? subject.label ?? '');
  const title = showPlay && pick.title ? `<div class="pick">${esc(pick.title)}</div>` : '';
  return `<div class="match"><div class="teams small">${teams}</div>${title}${signal.why ? `<p class="sub">${esc(signal.why)}</p>` : ''}</div>`;
}

function reasons(subject: StorySubject, shown?: StoryReason): string {
  // 'matchup' reasons are the pieces of a matchup edge, already drawn as its cards.
  const items = (subject.reasons ?? []).filter((r) => r !== shown && r.agrees && r.kind !== 'stacked' && r.kind !== 'matchup' && r.text);
  if (!items.length) return '';
  const tick = '<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#22C55E" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
  return card(kicker('What else points this way') + items.map((r) => {
    const text = String(r.text).replace(/^Agrees:\s*/i, '');
    return `<div class="row top">${tick}<span class="grow">${esc(text.charAt(0).toUpperCase() + text.slice(1))}</span></div>`;
  }).join(''));
}

function words(story: StoryPayload): string[] {
  const blocks = story.blocks ?? [];
  const read = blocks.find((b) => b.type === 'read')?.paragraphs ?? [];
  const article = blocks.find((b) => b.type === 'article')?.sections ?? [];
  if (article.length) {
    return article.map((s) => `<section class="article">${s.heading?.trim() ? `<h2>${esc(s.heading)}</h2>` : ''}${(s.paragraphs ?? []).map(para).join('')}</section>`);
  }
  return read.length ? [`<section class="article">${read.map(para).join('')}</section>`] : [];
}

const STYLE = `
:root{--green:#22C55E;--ink:#F8FAFC;--mute:#94A3B8;--card:#141414;--edge:#262626}
*{box-sizing:border-box}html,body{margin:0;background:#0A0A0A;color:var(--ink);font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Inter,Roboto,"Helvetica Neue",Arial,sans-serif;-webkit-text-size-adjust:100%}
main{max-width:620px;margin:0 auto;padding:22px 18px 40px;display:flex;flex-direction:column;gap:14px}
.meta{display:flex;align-items:center;gap:10px;flex-wrap:wrap}.chip{font-size:11px;font-weight:700;letter-spacing:.08em;border:1px solid;border-radius:999px;padding:5px 10px}.meta .when{font-size:12px;color:var(--mute)}
h1{margin:2px 0 0;font-size:26px;line-height:1.15;font-weight:800;letter-spacing:-.02em}
h2{margin:0 0 8px;font-size:20px;line-height:1.25;font-weight:800;letter-spacing:-.01em}
.card{background:var(--card);border:1px solid var(--edge);border-radius:20px;padding:16px;display:flex;flex-direction:column;gap:12px}
.kicker{font-size:11px;font-weight:700;letter-spacing:.08em;color:var(--mute);text-transform:uppercase}.kicker.green{color:var(--green)}
.big{display:flex;align-items:baseline;gap:10px;flex-wrap:wrap}.big .num{font-size:40px;font-weight:800;letter-spacing:-.02em;line-height:1}.big .txt{font-size:16px;font-weight:600}
.big.spread{justify-content:space-between}.big.spread>span{display:flex;align-items:baseline;gap:8px}.temp{font-size:15px;font-weight:700;color:var(--mute)}
.sub{margin:0;font-size:13px;color:var(--mute)}.body{margin:0;font-size:15px;line-height:1.55}.strong{font-size:17px;font-weight:700}
.teams{display:flex;align-items:center;gap:8px;font-size:17px;font-weight:700;flex-wrap:wrap}.teams.small{font-size:13px;font-weight:500;color:var(--mute);gap:6px}.at{color:var(--mute);font-weight:500;font-size:13px}
.badge{flex:none;border-radius:50%;background:#F1F5F9;color:#0A0A0A;font-weight:800;display:inline-flex;align-items:center;justify-content:center;overflow:hidden}.badge img{object-fit:contain}
.who{display:flex;align-items:center;gap:12px}.name{font-size:18px;font-weight:700;margin-bottom:4px}
.face{flex:none;border-radius:50%;background:#1F1F1F;color:var(--mute);font-weight:800;display:inline-flex;align-items:center;justify-content:center;overflow:hidden}.face img{object-fit:cover;width:100%;height:100%}
.play{display:flex;align-items:center;justify-content:space-between;gap:12px;background:rgba(34,197,94,.10);border:1px solid var(--green);border-radius:14px;padding:12px 14px}.pick{font-size:18px;font-weight:700;margin-top:2px}.price{font-size:16px;font-weight:700;color:var(--mute)}
.row{display:flex;align-items:center;gap:10px;font-size:14px;font-weight:600}.row.top{align-items:flex-start}.row svg{flex:none;margin-top:1px}.grow{flex:1}.dot{width:8px;height:8px;border-radius:50%;background:var(--green);flex:none}
.pill{font-size:12px;font-weight:700;color:var(--green);background:rgba(34,197,94,.12);border-radius:999px;padding:4px 9px;white-space:nowrap}
.tally{display:flex;flex-wrap:wrap;gap:5px}.tile{width:18px;height:18px;border-radius:5px;background:#3F3F46}.tile.on{background:var(--green)}
.dots{display:flex;gap:6px}.res{flex:1;max-width:30px;aspect-ratio:1;border-radius:50%;background:#3F3F46;color:var(--mute);font-size:11px;font-weight:800;display:flex;align-items:center;justify-content:center}.res.w{background:var(--green);color:#052E16}
.games{display:grid;grid-template-columns:repeat(4,1fr);gap:8px}.game{background:#1C1C1C;border:1px solid var(--edge);border-radius:12px;padding:8px 6px;display:flex;flex-direction:column;align-items:center;gap:3px}.game .opp{font-size:11px;font-weight:700;color:var(--mute)}.game .score{font-size:13px;font-weight:700}.res-letter{font-size:11px;font-weight:800;color:#EF4444}.game.w .res-letter{color:var(--green)}
.meter{height:10px;border-radius:5px;background:#3F3F46;overflow:hidden}.meter span{display:block;height:100%;background:var(--green);border-radius:5px}
.bars{position:relative;height:138px;display:flex;align-items:flex-end;gap:5px}.bar{flex:1;display:flex;flex-direction:column;align-items:center;justify-content:flex-end;gap:4px;height:100%}.bar .val{font-size:10px;font-weight:600}.bar .val.miss{color:var(--mute)}.bar .fill{width:100%;border-radius:5px 5px 2px 2px;background:#3F3F46}.bar .fill.on{background:var(--green)}.bar .opp{font-size:9px;font-weight:600;color:var(--mute);height:14px}
.line{position:absolute;left:0;right:0;border-top:2px dashed #F8FAFC;opacity:.75}.line em{position:absolute;right:0;top:-16px;font-style:normal;font-size:10px;font-weight:700;background:#0A0A0A;padding:0 4px;border-radius:4px}
.gauge{position:relative;height:10px;border-radius:5px;background:linear-gradient(90deg,#3F3F46 50%,rgba(34,197,94,.35) 50%)}.gauge .mid{position:absolute;left:50%;top:-3px;bottom:-3px;width:2px;background:var(--mute)}.gauge .pin{position:absolute;top:-5px;width:20px;height:20px;margin-left:-10px;border-radius:50%;background:var(--green);border:3px solid #0A0A0A}
.gauge-labels{display:flex;justify-content:space-between;font-size:11px;color:var(--mute);padding-left:50%}
.field{width:100%;height:auto;display:block;border-radius:14px}.gust{animation:blow 2.4s linear infinite}.g2{animation-duration:1.8s}.g3{animation-duration:2.9s}@keyframes blow{to{stroke-dashoffset:-80}}
@media (prefers-reduced-motion:reduce){.gust{animation:none}}
.bands{display:flex;gap:3px}.bands span{flex:1;display:flex;flex-direction:column;gap:5px;font-size:11px;font-weight:500;color:var(--mute)}.bands i{height:8px;border-radius:4px;background:#3F3F46}.bands .on{color:var(--ink);font-weight:700}.bands .on i{background:#60A5FA}
.lock{align-items:center;text-align:center;border-color:var(--green)}.lock .strong{font-size:18px}
.cta{display:inline-flex;align-items:center;justify-content:center;height:50px;padding:0 26px;border-radius:14px;background:var(--green);color:#052E16;font-weight:800;font-size:15px;text-decoration:none}
.article{padding:6px 2px}.article .body+.body{margin-top:12px}.article .body{font-size:16px;line-height:1.65;color:#E2E8F0}
.also{font-size:13px;font-weight:700;color:var(--mute);letter-spacing:.06em;text-transform:uppercase;margin-top:8px}
.foot{font-size:11px;color:var(--mute);text-align:center;padding-top:2px}
nav{max-width:620px;margin:0 auto;padding:14px 18px 0;display:flex;align-items:center;justify-content:space-between}nav a{color:var(--ink);text-decoration:none;font-weight:800;font-size:17px}nav a.small{font-size:13px;font-weight:600;color:var(--mute)}
/* Editorial layout shared by the web and both embedded readers. */
:root{--paper:#f8f9f6;--body:#28352e;--secondary:#57675f;--brand:#087748;--rule:#dae2dc}
body,html{background:var(--paper);color:#101d16}
body{overflow-wrap:anywhere}
nav{max-width:1080px;padding:20px 22px;border-bottom:1px solid var(--rule);gap:16px}
nav a{color:inherit;letter-spacing:-.045em}nav a.small{color:var(--brand);letter-spacing:0}
nav a span{color:var(--brand)}
main{display:block;max-width:1080px;padding:clamp(28px,5vw,72px) 20px 64px}
header{max-width:780px;margin:auto}
.meta{color:var(--brand);font-size:11px;letter-spacing:.12em;font-weight:760}
.meta .when{color:var(--secondary);letter-spacing:0}
/* Match the landing page hero and section headings in AgentTour.css. */
h1{font-size:clamp(31px,4.2vw,52px);font-weight:730;line-height:1.02;letter-spacing:-.033em;margin:18px 0;text-wrap:balance}
.dek{font-size:clamp(17px,2vw,21px);line-height:1.5;letter-spacing:-.015em;text-wrap:pretty;color:var(--secondary);margin:0}
.byline{display:flex;align-items:center;gap:12px;margin-top:24px;font-size:14px;font-weight:680}
.byline small{display:block;color:var(--secondary);font-size:13px;font-weight:450;margin-top:3px}
.seal{display:grid;place-items:center;width:42px;height:42px;background:#092f22;border-radius:50%}.seal img{width:26px;height:26px;object-fit:contain}
.prose,.data,footer,.archive{max-width:720px;margin:auto}
header+.prose,.broadcast+.prose,.ticket+.prose,.data.top+.prose{margin-top:clamp(28px,3.5vw,42px)}
.data.top{margin-block:16px 0}.data.top .pick{font-size:17px;font-weight:700}
.article{padding:0;margin:0 0 32px}
.article h2,.archive h2{font-size:clamp(23px,2.6vw,32px);font-weight:750;line-height:1.06;letter-spacing:-.035em;margin:0 0 14px}
.article .body{font-size:clamp(17px,1.6vw,19px);line-height:1.72;color:var(--body)}
.data{display:grid;gap:12px;margin-block:26px 38px;min-width:0;grid-template-columns:minmax(0,1fr)}
.card{color:var(--ink);background:#0c1d19;--card:#0c1d19;--mute:#b2c7bd;--green:#55eca2;border:0;padding:clamp(18px,3vw,28px)}
.card .play{flex-wrap:wrap}
.stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(120px,1fr));gap:16px}.stat .num{font-size:38px;font-weight:800;letter-spacing:-.02em;line-height:1;color:var(--green);margin-top:8px}.stat .cap{font-size:13px;font-weight:600;color:var(--mute);margin-top:6px}
.matches{display:flex;flex-direction:column;gap:8px}.match{display:flex;flex-direction:column;gap:6px;padding:12px 14px;border-radius:14px;background:#ffffff0f}.match .pick{font-size:16px;margin:0}.match .teams.small{color:var(--ink);font-weight:600}
.part{display:flex;flex-direction:column;gap:12px;min-width:0}.part+.part{border-top:1px solid #ffffff24;padding-top:18px;margin-top:6px}
.also,.foot{color:var(--secondary)}
footer{border-top:1px solid var(--rule);padding-top:24px;text-align:center}
footer a,.archive a{color:var(--brand);font-weight:700;text-decoration:none}
.archive a{display:block;border-bottom:1px solid var(--rule);padding:28px 0}
.archive time{display:block;font-size:13px;margin-bottom:10px;color:var(--secondary)}
.archive p{color:var(--body);font-weight:400;line-height:1.6}
@media(max-width:500px){nav{padding:14px 20px}.meta .when{font-size:11px}.byline{margin-top:18px}}
`;

const navigation = '<nav><a href="/">Wager<span>Proof</span></a><a class="small" href="/stories/">Edge Stories</a></nav>';

export function renderArchive(stories: StoryPayload[]) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>Edge Stories | WagerProof</title><link rel="canonical" href="https://wagerproof.bet/stories/"><style>${STYLE}</style></head>
    <body>${navigation}<main><div class="archive"><h1>Edge Stories</h1>
    ${stories.map(s => `<a href="/stories/${esc(s.id)}"><time datetime="${esc(s.published_at)}">${esc(when(s.published_at))}</time><h2>${esc(s.title)}</h2>${para(s.teaser)}</a>`).join('') || '<p>No stories published yet.</p>'}
    </div></main></body></html>`;
}


export function renderStoryPage(story: StoryPayload, opts: RenderOptions): string {
  const situation = story.situation ?? story.facts?.situation ?? '';
  const meta = SITUATIONS[situation] ?? { label: 'EDGE', color: GREEN };
  const subjects = story.facts?.subjects ?? [];
  // A recap is about a whole day, so no one game leads it or heads the cover.
  const locked = story.picks_locked === true;
  const showPlay = story.has_picks === true && !locked;
  const allowMatchup = !locked && situation !== 'recap';
  const lead = allowMatchup ? subjects[0] : undefined;
  const facts = matchupFacts(lead);
  const pick: StoryPick | undefined = lead ? facts.pick : allowMatchup && showPlay ? story.picks?.[0] : undefined;
  const sport = String(pick?.sport ?? lead?.sport ?? '').toUpperCase();
  const startsAt = facts.start_time_known === false ? null : pick?.starts_at ?? lead?.starts_at;
  const broadcast = pick && renderBroadcast({ pick, subject: lead, sport, situation, startsAt, showPlay });
  const whenText = broadcast ? '' : [sport, when(startsAt)].filter(Boolean).join(' · ');
  const title = story.title ?? '';
  const read = story.blocks?.find((b) => b.type === 'read')?.paragraphs ?? [];
  const description = locked ? (story.teaser ?? title) : (read[0] ?? story.teaser ?? title);

  const sections = locked ? [] : words(story);
  const minutes = Math.max(1, Math.ceil(sections.join(' ').replace(/<[^>]*>/g, ' ').trim().split(/\s+/).length / 210));
  const date = story.published_at ? new Date(story.published_at).toLocaleDateString('en-US', { timeZone: 'America/New_York', month: 'long', day: 'numeric', year: 'numeric' }) : 'Preview';
  const heading = `<header><div class="meta">${esc(meta.label)}<span class="when">${esc(whenText)}</span></div>
    <h1>${esc(title)}</h1>${story.teaser && story.teaser !== title ? `<p class="dek">${esc(story.teaser)}</p>` : ''}
    <div class="byline"><span class="seal" aria-hidden="true"><img src="${STORY_LOGO}" alt=""></span><div>WagerProof<small>${date}${locked ? ' · Members only' : ' · ' + minutes + ' min read'}</small></div></div></header>`;
  const body: string[] = [];
  if (locked) {
    // A locked reader got no facts from the server, so there is nothing here to leak.
    body.push(`<section class="card lock"><div class="kicker green">Members only</div><div class="strong">The pick is for WagerProof Pro members</div><a class="cta" href="https://wagerproof.bet/account">Unlock the pick</a></section>`);
  } else if (situation === 'recap') {
    body.push(...recapCards(subjects));
  } else {
    // Each signal is drawn once, with every play that matches it listed under it.
    // Repeating a signal's definition and record under each play read as clutter.
    const signals = new Map<string, { head: string[]; plays: string[] }>();
    const perSubject = subjects.map((subject) => signalsOf(situation, subject.facts ?? {}));
    subjects.forEach((subject, i) => perSubject[i].forEach((sig) => {
      const entry = signals.get(sig.key) ?? { head: sig.head, plays: [] };
      const row = playRow(subject, sig, showPlay);
      if (!entry.plays.includes(row)) entry.plays.push(row);
      signals.set(sig.key, entry);
    }));
    const signalCards = [...signals.values()].map(({ head, plays }) => group([...head,
      card(kicker(plays.length === 1 ? (subjects.length === 1 ? 'Why it fires in this game' : 'The play that matches') : `${plays.length} plays that match`)
        + `<div class="matches">${plays.join('')}</div>`)]));

    const later: string[] = [];
    subjects.forEach((subject, i) => {
      const header = i === 0 && broadcast?.ticket ? '' : subjectHeader(subject, showPlay);
      const groups = triggerGroups(situation, subject.facts ?? {}, i === 0 && broadcast?.hasConsensus);
      if (i === 0) {
        // The lead gets its matchup, every other graphic, then the signals, then the rest.
        body.push(header, ...groups.map(group), ...signalCards, reasons(subject, broadcast?.model));
      } else if (groups.length) {
        // A later play is one card: its matchup, its bet and the number behind it together.
        later.push(group([header, ...groups[0].slice(0, 1)]));
      } else if (!perSubject[i].length) {
        later.push(header);
      }
      // A later play backed only by signals is already listed under each of them.
    });
    if (later.length) body.push('<div class="also">Also in this story</div>', ...later);
    // Owner-written stories can have picks without any detector subjects.
    if (!subjects.length && showPlay) {
      body.push(...(story.picks ?? []).slice(broadcast?.ticket ? 1 : 0).filter((p) => p?.title).map((p) =>
        card(`<div class="play"><div><div class="kicker green">The play</div><div class="pick">${esc(p.title)}</div></div></div>`)));
    }

  }

  const leadText = sections.shift() ?? '';
  const top = showPlay && situation !== 'recap' ? picksOnTop(subjects, !!broadcast?.ticket) : '';
  const post = `<article>${heading}${broadcast?.html ?? ''}${top}
    <div class="prose">${leadText}</div>
    ${body.some(Boolean) ? `<div class="data">${body.filter(Boolean).join('')}</div>` : ''}
    <div class="prose">${sections.join('')}</div></article>
    <footer><a href="/stories/">More Edge Stories →</a>${story.published_at ? `<p class="foot">Numbers as of ${esc(when(story.published_at))}. Lines move.</p>` : ''}</footer>`;
  const jsonLd = `<script type="application/ld+json">${JSON.stringify({
    '@context': 'https://schema.org', '@type': 'BlogPosting', author: { '@type': 'Organization', name: 'WagerProof' }, headline: title, description,
    datePublished: story.published_at ?? undefined, mainEntityOfPage: opts.url,
    isAccessibleForFree: !locked,
    publisher: { '@type': 'Organization', name: 'WagerProof', url: 'https://wagerproof.bet' },
  }).replace(/</g, '\\u003c')}</script>`;

  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">`
    + `<title>${esc(title)} | WagerProof</title><meta name="description" content="${esc(description)}">`
    + `<link rel="canonical" href="${esc(opts.url)}"><meta property="og:type" content="article"><meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(description)}"><meta property="og:url" content="${esc(opts.url)}"><meta name="twitter:card" content="summary">`
    + `<meta name="theme-color" content="#f8f9f6"><style>${STYLE}${broadcast ? BROADCAST_STYLE : ''}</style>${jsonLd}</head><body>${navigation}<main>${post}</main></body></html>`;
}

/** What a missing or unpublished story gets. */
export function renderStoryNotFound(): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex"><title>Story not found | WagerProof</title><style>${STYLE}</style></head><body><main><h1>This story is not available</h1><p class="sub">It may have been taken down, or the link is wrong.</p><a class="cta" href="https://wagerproof.bet/">Go to WagerProof</a></main></body></html>`;
}
